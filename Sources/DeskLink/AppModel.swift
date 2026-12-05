import AppKit
import DeskLinkCore
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    private(set) var config: AppConfig
    private(set) var controllers: [UUID: DesktopController] = [:]
    var sidebar: SidebarItem? = .overview
    @ObservationIgnored private var sigtermSource: DispatchSourceSignal?
    private(set) var files: FilesModel!
    private(set) var plugins: PluginStore!
    private(set) var peers: PeerManager!

    init() {
        config = ConfigStore.load()
        assignPeerPorts()
        for d in config.desktops { makeController(for: d) }

        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdownAll() }
        }
        // `kill`/`killall` should also close the ssh control connections instead of orphaning them.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        sigtermSource = term
        // Transfers write to pipes; a dead peer must surface as an error, not kill the app.
        signal(SIGPIPE, SIG_IGN)
        files = FilesModel(app: self)
        plugins = PluginStore(app: self)
        peers = PeerManager(app: self)

        // Coming back from Terminal (e.g. after an ssh login there): retry desktops that failed auth and refresh plugin displays.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for c in self.controllers.values {
                    if case .authError = c.state { c.connect() }
                }
                self.plugins.refreshVisible()
            }
        }

        for d in config.desktops where d.autoConnect {
            controllers[d.id]?.connect()
        }
        Task {
            for d in config.desktops {
                await controllers[d.id]?.refreshMount(label: d.label)
                if d.mountEnabled, controllers[d.id]?.mounted == false {
                    await controllers[d.id]?.setMount(true, label: d.label)
                }
            }
        }
    }

    var desktops: [Desktop] { config.desktops }

    func desktop(_ id: UUID) -> Desktop? { config.desktops.first { $0.id == id } }

    func controller(_ id: UUID) -> DesktopController? { controllers[id] }

    private func makeController(for d: Desktop) {
        let c = DesktopController(desktop: d)
        c.desiredForwards = { [weak self] in self?.desktop(d.id)?.forwards ?? [] }
        controllers[d.id] = c
    }

    /// Projects are stored with the desktops in config.json.
    func mutateProjects(_ change: (inout [Project]) -> Void) {
        change(&config.projects)
        ConfigStore.save(config)
    }

    private func update(_ id: UUID, _ change: (inout Desktop) -> Void) {
        guard let i = config.desktops.firstIndex(where: { $0.id == id }) else { return }
        change(&config.desktops[i])
        ConfigStore.save(config)
    }

    // MARK: Desktops

    func validateNewDesktop(host: String, label: String) -> String? {
        if !Validate.host(host) { return "Enter a valid hostname (letters, digits, dots, dashes)." }
        if config.desktops.contains(where: { $0.host.caseInsensitiveCompare(host) == .orderedSame }) {
            return "That desktop is already in the list."
        }
        if !Validate.label(label) { return "Label: up to 40 letters, digits, - or _." }
        if config.desktops.contains(where: { $0.label == label }) { return "That label is already used." }
        return nil
    }

    /// Gives every desktop a stable, unique loopback port for peer links.
    private func assignPeerPorts() {
        var used = Set(config.desktops.compactMap(\.peerPort))
        var changed = false
        for i in config.desktops.indices where config.desktops[i].peerPort == nil {
            guard let p = Peers.freePort(used: used) else { break }
            config.desktops[i].peerPort = p
            used.insert(p)
            changed = true
        }
        if changed { ConfigStore.save(config) }
    }

    func addDesktop(host: String, label: String) {
        let used = Set(config.desktops.compactMap(\.peerPort))
        let d = Desktop(host: host, label: label, peerPort: Peers.freePort(used: used))
        config.desktops.append(d)
        ConfigStore.save(config)
        makeController(for: d)
        sidebar = .desktop(d.id)
        controllers[d.id]?.connect()
    }

    func removeDesktop(_ id: UUID) async {
        guard let d = desktop(id), let c = controllers[id] else { return }
        c.disconnect()
        await c.refreshMount(label: d.label)
        if c.mounted { await c.setMount(false, label: d.label) }
        controllers[id] = nil
        config.desktops.removeAll { $0.id == id }
        for i in config.projects.indices { config.projects[i].terminals.removeAll { $0.desktopID == id } }
        ConfigStore.save(config)
        files.desktopRemoved(id)
        if sidebar == .desktop(id) { sidebar = .overview }
    }

    func setAutoConnect(_ id: UUID, _ on: Bool) {
        update(id) { $0.autoConnect = on }
    }

    // MARK: Forwards

    func validateForward(_ id: UUID, direction: ForwardDirection, macPort: Int?, desktopPort: Int?) -> String? {
        guard let mp = macPort, Validate.macPort(mp) else { return "Mac port must be 1024–65535." }
        guard let dp = desktopPort, Validate.desktopPort(dp) else { return "Desktop port must be 1–65535." }
        // A Mac port can only be bound once across all desktops for -L.
        if direction == .desktopToMac,
           config.desktops.flatMap(\.forwards).contains(where: { $0.direction == .desktopToMac && $0.macPort == mp }) {
            return "Mac port \(mp) is already used by another forward."
        }
        if direction == .macToDesktop,
           desktop(id)?.forwards.contains(where: { $0.direction == .macToDesktop && $0.desktopPort == dp }) == true {
            return "Desktop port \(dp) is already used by another forward on this desktop."
        }
        return nil
    }

    func addForward(_ id: UUID, _ f: PortForward) {
        update(id) { $0.forwards.append(f) }
        Task { await controllers[id]?.sync(f) }
    }

    func setForward(_ id: UUID, forwardID: UUID, enabled: Bool) {
        update(id) { d in
            if let i = d.forwards.firstIndex(where: { $0.id == forwardID }) { d.forwards[i].enabled = enabled }
        }
        guard let f = desktop(id)?.forwards.first(where: { $0.id == forwardID }) else { return }
        Task { await controllers[id]?.sync(f) }
    }

    func removeForward(_ id: UUID, forwardID: UUID) {
        guard let f = desktop(id)?.forwards.first(where: { $0.id == forwardID }) else { return }
        Task {
            await controllers[id]?.deactivate(f)
            update(id) { $0.forwards.removeAll { $0.id == forwardID } }
        }
    }

    // MARK: Mounts

    func setMount(_ id: UUID, _ on: Bool) {
        guard let d = desktop(id) else { return }
        update(id) { $0.mountEnabled = on }
        Task { await controllers[id]?.setMount(on, label: d.label) }
    }

    func shutdownAll() {
        peers.unmountAllBlocking()
        controllers.values.forEach { $0.shutdown() }
    }
}

enum SidebarItem: Hashable {
    case overview
    case desktop(UUID)
    case plugins
    case plugin(String)
    case project(UUID)
}

extension AppModel {
    var connectedCount: Int { controllers.values.filter { $0.state.isConnected }.count }
    var sessionCount: Int { controllers.values.reduce(0) { $0 + $1.runningSessions.count } }
    var activeForwardCount: Int { controllers.values.reduce(0) { $0 + $1.activeForwards.count } }
    var totalForwardCount: Int { desktops.reduce(0) { $0 + $1.forwards.filter(\.enabled).count } }

    /// One-line summary for sidebar rows and menu bar: "2 sessions · 1 port".
    func summary(_ d: Desktop) -> String {
        guard let c = controller(d.id) else { return "" }
        switch c.state {
        case .connected:
            var parts: [String] = []
            parts.append(c.runningSessions.count == 1 ? "1 session" : "\(c.runningSessions.count) sessions")
            if !c.activeForwards.isEmpty { parts.append(c.activeForwards.count == 1 ? "1 port" : "\(c.activeForwards.count) ports") }
            if c.mounted { parts.append("mounted") }
            return parts.joined(separator: " · ")
        case let .retrying(_, at): return "Reconnecting \(at.formatted(.relative(presentation: .named)))"
        default: return c.state.shortText
        }
    }

    func connectAll() {
        for c in controllers.values where c.state == .idle || c.state.isAuthOrError { c.connect() }
    }
}
