import AppKit
import DeskLinkCore
import Foundation
import Observation
import UniformTypeIdentifiers

struct Plugin: Identifiable, Hashable {
    /// File name, e.g. `desktop-health.sh`. Stable across edits.
    var id: String
    var url: URL
    var manifest: PluginManifest
}

struct PluginRunState {
    var output = ""
    var status: Int32?
    var running = false
    var lastRun: Date?
    /// Label of the button that produced `output`, or nil for the plugin's own display script.
    var source: String?
}

@MainActor
@Observable
final class PluginStore {
    unowned let app: AppModel
    private(set) var plugins: [Plugin] = []
    /// What the bundled catalog (the repo's `plugins/` folder) offers.
    private(set) var catalog: [CatalogPlugin] = []
    private(set) var states: [String: PluginRunState] = [:]
    private(set) var favourites: Set<String>
    private var desktopChoice: [String: UUID]
    /// Non-favourite plugins only auto-refresh while the Plugins window is open.
    var windowOpen = false

    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    static var directory: URL { ConfigStore.directory.appendingPathComponent("plugins", isDirectory: true) }

    init(app: AppModel) {
        self.app = app
        let d = UserDefaults.standard
        favourites = Set(d.stringArray(forKey: "plugins.favourites") ?? [])
        desktopChoice = (d.data(forKey: "plugins.desktops")).flatMap { try? JSONDecoder().decode([String: UUID].self, from: $0) } ?? [:]
        // Nothing is preinstalled: a new user starts with an empty folder and installs from the catalog.
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        catalog = PluginCatalog.load()
        reload()
        watch()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    var sorted: [Plugin] {
        plugins.sorted { a, b in
            let fa = favourites.contains(a.id), fb = favourites.contains(b.id)
            if fa != fb { return fa }
            return a.manifest.name.localizedStandardCompare(b.manifest.name) == .orderedAscending
        }
    }

    var favouritePlugins: [Plugin] { sorted.filter { favourites.contains($0.id) } }

    func state(_ p: Plugin) -> PluginRunState { states[p.id] ?? PluginRunState() }

    // MARK: Loading

    func reload() {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil,
                                                options: [.skipsHiddenFiles])) ?? []
        plugins = urls
            .filter { ["sh", "zsh", "bash"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let fallback = url.deletingPathExtension().lastPathComponent
                return Plugin(id: url.lastPathComponent, url: url, manifest: PluginManifest.parse(text, fallbackName: fallback))
            }
        let ids = Set(plugins.map(\.id))
        states = states.filter { ids.contains($0.key) }
    }

    /// Re-read the folder whenever a plugin is added, removed or saved (editors save by rename).
    private func watch() {
        let fd = open(Self.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let before = self.plugins
                self.reload()
                // Re-run display scripts that changed so edits show up immediately.
                for p in self.plugins where !before.contains(p) && p.manifest.display { self.refresh(p) }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    // MARK: Favourites / targets

    func toggleFavourite(_ p: Plugin) {
        if favourites.contains(p.id) { favourites.remove(p.id) } else { favourites.insert(p.id) }
        UserDefaults.standard.set(Array(favourites), forKey: "plugins.favourites")
        if favourites.contains(p.id), state(p).lastRun == nil { refresh(p) }
    }

    /// The desktop a desktop-target plugin runs on: the one you picked, else the first desktop.
    func desktop(for p: Plugin) -> Desktop? {
        if let id = desktopChoice[p.id], let d = app.desktop(id) { return d }
        return app.desktops.first
    }

    func setDesktop(_ id: UUID, for p: Plugin) {
        desktopChoice[p.id] = id
        if let data = try? JSONEncoder().encode(desktopChoice) { UserDefaults.standard.set(data, forKey: "plugins.desktops") }
        states[p.id] = PluginRunState()
        refresh(p)
    }

    func targetLabel(_ p: Plugin) -> String {
        p.manifest.target == .mac ? "Mac" : (desktop(for: p)?.label ?? "no desktop")
    }

    // MARK: Running

    private func env(_ p: Plugin, desktop: Desktop?) -> [String: String] {
        var e = ["DESKLINK_PLUGIN": p.manifest.name, "DESKLINK_TARGET": p.manifest.target.rawValue]
        if let scripts = Self.scriptsDirectory { e["DESKLINK_SCRIPTS"] = scripts }
        if let d = desktop { e["DESKLINK_HOST"] = d.host; e["DESKLINK_LABEL"] = d.label }
        return e
    }

    private func tick() {
        for p in plugins where p.manifest.display && p.manifest.refresh > 0 {
            guard favourites.contains(p.id) || windowOpen else { continue }
            let s = state(p)
            guard !s.running else { continue }
            if let last = s.lastRun, Date().timeIntervalSince(last) < Double(p.manifest.refresh) { continue }
            if p.manifest.target == .desktop {
                // Don't hammer a desktop that's down; manual refresh still tries.
                guard let d = desktop(for: p), app.controller(d.id)?.state.isConnected == true else { continue }
            }
            refresh(p)
        }
    }

    /// Runs the plugin's script body and shows its output.
    func refresh(_ p: Plugin) {
        guard p.manifest.display else { return }
        guard let script = try? String(contentsOf: p.url, encoding: .utf8) else { return }
        execute(p, label: nil, mac: { [url = p.url] shellPath in (shellPath, [url.path]) }, remote: script)
    }

    /// `run` buttons show their output in the display area; `terminal` buttons open Terminal.
    func press(_ b: PluginManifest.Button, of p: Plugin) {
        if b.onMac {
            let d = p.manifest.target == .desktop ? desktop(for: p) : nil
            if p.manifest.target == .desktop && d == nil { return }
            if b.terminal {
                TerminalLauncher.openLocal(command: b.command, shell: p.manifest.shell, tag: b.label, env: env(p, desktop: d))
            } else {
                execute(p, label: b.label, local: true, desktop: d,
                        mac: { [cmd = b.command] shellPath in (shellPath, ["-c", cmd]) }, remote: b.command)
            }
            return
        }
        if b.terminal {
            switch p.manifest.target {
            case .mac:
                TerminalLauncher.openLocal(command: b.command, shell: p.manifest.shell, tag: b.label,
                                           env: env(p, desktop: nil))
            case .desktop:
                guard let d = desktop(for: p), let c = app.controller(d.id) else { return }
                let cmd = remoteScriptCommand(b.command, shell: p.manifest.shell, env: env(p, desktop: d))
                TerminalLauncher.open(host: c.host, socket: c.socketPath, remoteCommand: cmd, tag: "plugin-\(b.label)")
            }
            return
        }
        execute(p, label: b.label, mac: { [cmd = b.command] shellPath in (shellPath, ["-c", cmd]) }, remote: b.command)
    }

    /// Setup scripts bundled in DeskLink.app (Contents/Resources/scripts), for plugins that run them.
    static var scriptsDirectory: String? {
        guard let r = Bundle.main.resourcePath else { return nil }
        let dir = (r as NSString).appendingPathComponent("scripts")
        return FileManager.default.fileExists(atPath: dir) ? dir : nil
    }

    private func execute(_ p: Plugin, label: String?, local: Bool = false, desktop pinned: Desktop? = nil,
                         mac: @escaping (String) -> (String, [String]), remote: String) {
        var s = state(p)
        guard !s.running else { return }
        s.running = true
        states[p.id] = s
        let timeout: TimeInterval = label == nil ? 60 : 300

        Task {
            let r: ProcResult
            switch local ? .mac : p.manifest.target {
            case .mac:
                let (exe, args) = mac(p.manifest.shell == "bash" ? "/bin/bash" : "/bin/zsh")
                r = await ProcessRunner.run(exe, args, timeout: timeout, extraEnv: env(p, desktop: pinned))
            case .desktop:
                guard let d = desktop(for: p), let c = app.controller(d.id) else {
                    r = ProcResult(status: 1, out: "", err: "Add a desktop first.")
                    break
                }
                if c.state == .idle { c.connect() }
                r = await c.exec(remoteScriptCommand(remote, shell: p.manifest.shell, env: env(p, desktop: d)),
                                 timeout: timeout)
            }
            var text = stripANSI(r.out)
            let err = stripANSI(r.err).split(separator: "\n")
                .filter { !$0.hasPrefix("Warning: Permanently added") }.joined(separator: "\n")
            if !err.isEmpty { text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + err }
            if r.timedOut { text += "\n(timed out after \(Int(timeout))s)" }
            text = text.trimmingCharacters(in: .newlines)
            if text.count > 8000 { text = "…" + text.suffix(8000) }
            if text.isEmpty { text = r.ok ? (label == nil ? "(no output)" : "Done.") : "Exited with status \(r.status)." }
            states[p.id] = PluginRunState(output: text, status: r.timedOut ? -1 : r.status, running: false,
                                          lastRun: Date(), source: label)
        }
    }

    /// After you come back from Terminal, refresh what's on screen.
    func refreshVisible() {
        for p in plugins where p.manifest.display && (favourites.contains(p.id) || windowOpen) {
            if p.manifest.target == .desktop,
               let d = desktop(for: p), app.controller(d.id)?.state.isConnected != true { continue }
            refresh(p)
        }
    }

    // MARK: Files

    func newPlugin(name: String, target: PluginManifest.Target) -> Plugin? {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { s, c in if !(c == "-" && s.hasSuffix("-")) { s.append(c) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var file = (slug.isEmpty ? "plugin" : slug) + ".sh"
        var i = 2
        while FileManager.default.fileExists(atPath: Self.directory.appendingPathComponent(file).path) {
            file = "\(slug.isEmpty ? "plugin" : slug)-\(i).sh"; i += 1
        }
        let url = Self.directory.appendingPathComponent(file)
        let text = PluginTemplate.template(name: name, target: target)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch { return nil }
        reload()
        let p = plugins.first { $0.id == file }
        if let p { favourites.insert(p.id); UserDefaults.standard.set(Array(favourites), forKey: "plugins.favourites") }
        return p
    }

    /// Opens in your default text editor (never in Terminal, which would execute it).
    func edit(_ p: Plugin) {
        var editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText)
        if editor == nil || editor?.lastPathComponent == "Terminal.app" {
            editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        }
        NSWorkspace.shared.open([p.url], withApplicationAt: editor!, configuration: NSWorkspace.OpenConfiguration())
    }

    func reveal(_ p: Plugin? = nil) {
        if let p { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
        else { NSWorkspace.shared.open(Self.directory) }
    }

    func trash(_ p: Plugin) {
        try? FileManager.default.trashItem(at: p.url, resultingItemURL: nil)
        favourites.remove(p.id)
        UserDefaults.standard.set(Array(favourites), forKey: "plugins.favourites")
        reload()
    }

    // MARK: Catalog

    enum CatalogStatus { case notInstalled, installed, differs }

    /// `differs` means the installed copy isn't the catalog's: a newer catalog version, or your edits.
    func status(_ c: CatalogPlugin) -> CatalogStatus {
        let url = Self.directory.appendingPathComponent(c.id)
        guard let mine = try? String(contentsOf: url, encoding: .utf8) else { return .notInstalled }
        return mine == c.text ? .installed : .differs
    }

    /// Copies the catalog script into the plugins folder (replacing an installed copy) and stars it.
    @discardableResult
    func install(_ c: CatalogPlugin) -> Bool {
        let url = Self.directory.appendingPathComponent(c.id)
        do {
            try c.text.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch { return false }
        favourites.insert(c.id)
        UserDefaults.standard.set(Array(favourites), forKey: "plugins.favourites")
        reload()
        if let p = plugins.first(where: { $0.id == c.id }), p.manifest.display { refresh(p) }
        return true
    }

    func reloadCatalog() { catalog = PluginCatalog.load() }
}
