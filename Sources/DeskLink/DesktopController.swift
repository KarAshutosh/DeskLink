import CryptoKit
import DeskLinkCore
import Foundation
import Observation

/// Runtime state and operations for one remote desktop: the control connection, active forwards,
/// screen sessions, and the SSHFS mount.
@MainActor
@Observable
final class DesktopController {
    enum ConnState: Equatable {
        case idle
        case connecting
        case connected
        case retrying(String, Date)
        case authError(String)
        case error(String)

        var isConnected: Bool { self == .connected }
    }

    let id: UUID
    let host: String
    let socketPath: String
    private let logPath: String

    var state: ConnState = .idle
    var activeForwards: Set<UUID> = []
    var forwardErrors: [UUID: String] = [:]
    /// screen sessions: running ones first (newest first), then ended ones that have saved output.
    var sessions: [ScreenSession] = []
    var sessionsError: String?
    /// nil until checked; false when screen is missing and couldn't be installed (see `screenError`).
    var screenReady: Bool?
    var screenError: String?
    var runningSessions: [ScreenSession] { sessions.filter(\.running) }
    var endedSessions: [ScreenSession] { sessions.filter { !$0.running } }
    var mounted = false
    var mountError: String?
    var busy = false

    // Peer links (see PeerManager). Reset whenever the control connection goes away.
    var peerLocalActive = false            // Mac 127.0.0.1:peerPort → this desktop's sshd
    var peerRemotePorts: Set<Int> = []     // ports of other desktops forwarded onto this desktop
    var peerApplied: Set<String>?          // peer aliases last applied here (nil = never / needs re-apply)
    var peerStatus: [String: String] = [:] // alias → "mounted" or an error
    var peerAppliedAt: Date?

    func resetPeers() {
        peerLocalActive = false
        peerRemotePorts = []
        peerApplied = nil
        peerStatus = [:]
    }

    /// Supplies the desired forwards from the config (so reconnects re-apply the latest set).
    var desiredForwards: () -> [PortForward] = { [] }

    private var master: Process?
    private var wantConnected = false
    private var attempt = 0
    private var retryTask: Task<Void, Never>?
    private var generation = 0
    /// While connected: saves each screen session's output every minute (what "ended" sessions show
    /// after a reboot) and refreshes the session list.
    private var upkeep: Task<Void, Never>?

    private static let ssh = "/usr/bin/ssh"
    private static let retryDelays: [TimeInterval] = [5, 15, 30, 60, 120, 300]

    init(desktop: Desktop) {
        id = desktop.id
        host = desktop.host
        let digest = SHA256.hash(data: Data(desktop.host.utf8))
        let short = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        let dir = ConfigStore.directory
        let cm = dir.appendingPathComponent("cm", isDirectory: true)
        let logs = dir.appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: cm, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        socketPath = cm.appendingPathComponent(short).path   // well under the 104-byte sun_path limit
        logPath = logs.appendingPathComponent("\(short).log").path
    }

    // MARK: Connection

    func connect() {
        wantConnected = true
        retryTask?.cancel()
        guard master == nil, state != .connecting else { return }
        Task { await startMaster() }
    }

    func disconnect() {
        wantConnected = false
        retryTask?.cancel()
        generation += 1
        if let p = master, p.isRunning { p.terminate() }   // ssh removes its control socket on SIGTERM
        master = nil
        activeForwards = []
        resetPeers()
        upkeep?.cancel(); upkeep = nil
        state = .idle
    }

    /// Synchronous teardown for app quit.
    func shutdown() {
        wantConnected = false
        retryTask?.cancel()
        if let p = master, p.isRunning { p.terminate(); p.waitUntilExit() }
        master = nil
    }

    private func startMaster() async {
        state = .connecting
        generation += 1
        let gen = generation

        // Replace any master left behind by a previous run, and clear a stale socket file
        // (ssh -M would otherwise silently run without multiplexing).
        let check = await ProcessRunner.run(Self.ssh, SSHArgs.control("check", host: host, socket: socketPath), timeout: 10)
        if check.ok {
            _ = await ProcessRunner.run(Self.ssh, SSHArgs.control("exit", host: host, socket: socketPath), timeout: 10)
        }
        try? FileManager.default.removeItem(atPath: socketPath)
        guard gen == generation, wantConnected else { return }

        FileManager.default.createFile(atPath: logPath, contents: nil)
        let log = FileHandle(forWritingAtPath: logPath)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.ssh)
        p.arguments = SSHArgs.master(host: host, socket: socketPath)
        p.environment = ProcessRunner.environment
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = log ?? FileHandle.nullDevice
        p.standardError = log ?? FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.masterExited(generation: gen) }
        }
        do {
            try p.run()
        } catch {
            state = .error("Could not start ssh: \(error.localizedDescription)")
            return
        }
        master = p

        // Wait for the control socket to answer.
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(500))
            guard gen == generation, p.isRunning else { return }
            let r = await ProcessRunner.run(Self.ssh, SSHArgs.control("check", host: host, socket: socketPath), timeout: 5)
            if r.ok {
                state = .connected
                attempt = 0
                await applyForwards()
                await installScreenHelper()
                await refreshSessions()
                startUpkeep(generation: gen)
                return
            }
        }
        if gen == generation { p.terminate() }  // exit handler schedules a retry
    }

    private func masterExited(generation gen: Int) {
        guard gen == generation else { return }
        master = nil
        activeForwards = []
        resetPeers()
        let tail = Self.lastLines(ofFile: logPath)
        guard wantConnected else { state = .idle; return }

        let lower = tail.lowercased()
        if lower.contains("permission denied") || lower.contains("certificate") || lower.contains("authentication")
            || lower.contains("host key verification failed") {
            state = .authError("SSH couldn't log in. Click Log In to try `ssh` in Terminal (it can ask for a passphrase or a new host key there), or check your key, ssh-agent and ~/.ssh/config, then click Connect.\n\(tail)")
            return
        }
        let delay = Self.retryDelays[min(attempt, Self.retryDelays.count - 1)]
        attempt += 1
        let reason = tail.isEmpty ? "Connection closed" : tail
        state = .retrying(reason, Date().addingTimeInterval(delay))
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, self.wantConnected, self.master == nil else { return }
            await self.startMaster()
        }
    }

    private static func lastLines(ofFile path: String) -> String {
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix("Warning: Permanently added") }
            .suffix(3).joined(separator: "\n")
    }

    // MARK: Forwards

    private func applyForwards() async {
        for f in desiredForwards() where f.enabled && !activeForwards.contains(f.id) {
            await activate(f)
        }
    }

    /// Bring a forward's runtime state in line with its desired state.
    func sync(_ f: PortForward) async {
        if f.enabled {
            if state.isConnected { await activate(f) } else { connect() }
        } else {
            await deactivate(f)
        }
    }

    private func activate(_ f: PortForward) async {
        guard state.isConnected, !activeForwards.contains(f.id) else { return }
        let r = await ProcessRunner.run(Self.ssh, SSHArgs.forwardOp("forward", f, host: host, socket: socketPath), timeout: 15)
        if r.ok {
            activeForwards.insert(f.id)
            forwardErrors[f.id] = nil
        } else {
            var msg = r.message
            if f.direction == .desktopToMac, let holder = await Self.localListener(port: f.macPort) {
                msg = "Mac port \(f.macPort) is already in use by \(holder)"
            }
            forwardErrors[f.id] = msg
        }
    }

    func deactivate(_ f: PortForward) async {
        forwardErrors[f.id] = nil
        guard activeForwards.contains(f.id) else { return }
        _ = await ProcessRunner.run(Self.ssh, SSHArgs.forwardOp("cancel", f, host: host, socket: socketPath), timeout: 15)
        activeForwards.remove(f.id)
    }

    private static func localListener(port: Int) async -> String? {
        let r = await ProcessRunner.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fcp"], timeout: 5)
        guard r.status == 0 else { return nil }
        var pid = "", cmd = ""
        for line in r.out.split(separator: "\n") {
            if line.hasPrefix("p") { pid = String(line.dropFirst()) }
            if line.hasPrefix("c") { cmd = String(line.dropFirst()); break }
        }
        return cmd.isEmpty ? nil : "\(cmd) (pid \(pid))"
    }

    func detectPorts() async -> Result<[ListeningPort], RemoteError> {
        let r = await exec(ListeningPort.command)
        return r.ok ? .success(ListeningPort.parse(r.out)) : .failure(RemoteError(message: r.message))
    }

    // MARK: Remote commands / screen

    /// `ssh -O forward|cancel` with an explicit spec on this desktop's control connection.
    func control(_ op: String, spec: [String]) async -> ProcResult {
        await ProcessRunner.run(Self.ssh, SSHArgs.controlForward(op, spec: spec, host: host, socket: socketPath), timeout: 15)
    }

    func exec(_ command: String, timeout: TimeInterval = 20) async -> ProcResult {
        await ProcessRunner.run(Self.ssh, SSHArgs.exec(command, host: host, socket: socketPath), timeout: timeout)
    }

    /// The helper script bundled in the app (Contents/Resources/scripts/desktop/dl-screen).
    static let screenHelper: String? = Bundle.main.resourceURL
        .map { $0.appendingPathComponent("scripts/desktop/dl-screen") }
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// Copies dl-screen to the desktop when it's missing or a different version, and installs screen
    /// (sudo apt-get/dnf/yum) if needed.
    func installScreenHelper() async {
        guard let script = Self.screenHelper else {
            screenReady = false; screenError = "This DeskLink build has no dl-screen helper. Rebuild with scripts/build-app.sh."
            return
        }
        let r = await exec(ScreenCommands.install(script: script), timeout: 180)
        let last = r.out.split(separator: "\n").last.map(String.init) ?? ""
        if r.ok && last == "ok" {
            screenReady = true; screenError = nil
        } else {
            screenReady = false
            screenError = last.hasPrefix("missing:") ? String(last.dropFirst(8)) : r.message
        }
    }

    private func startUpkeep(generation gen: Int) {
        upkeep?.cancel()
        upkeep = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled, gen == self.generation, self.state.isConnected else { return }
                if self.screenReady == true {
                    _ = await self.exec(ScreenCommands.snapshot, timeout: 60)
                    await self.refreshSessions()
                }
            }
        }
    }

    func refreshSessions() async {
        if screenReady == nil { await installScreenHelper() }
        guard screenReady == true else { sessions = []; sessionsError = screenError; return }
        let r = await exec(ScreenCommands.list)
        if r.ok {
            sessions = ScreenSession.parse(r.out).sorted { a, b in
                if a.running != b.running { return a.running }
                return (a.date ?? .distantPast) > (b.date ?? .distantPast)
            }
            sessionsError = nil
        } else {
            sessionsError = r.message
        }
    }

    func newSession(name: String, directory: String = "~", command: String?) async -> String? {
        let r = await exec(ScreenCommands.new(name: name, directory: directory, command: command), timeout: 30)
        await refreshSessions()
        return r.ok ? nil : r.message
    }

    func killSession(_ name: String) async -> String? {
        let r = await exec(ScreenCommands.kill(name: name))
        await refreshSessions()
        return r.ok ? nil : r.message
    }

    /// Renames a session on the desktop (screen's own name, so `screen -ls` shows it too). Returns an
    /// error message, or nil.
    func renameSession(_ old: String, to new: String) async -> String? {
        let r = await exec(ScreenCommands.rename(from: old, to: new), timeout: 20)
        await refreshSessions()
        if r.ok { return nil }
        let msg = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return msg.isEmpty ? r.message : msg
    }

    func forgetSession(_ name: String) async {
        _ = await exec(ScreenCommands.forget(name: name))
        await refreshSessions()
    }

    func capture(_ name: String, lines: Int = 60) async -> String {
        let r = await exec(ScreenCommands.capture(name: name, lines: lines), timeout: 10)
        guard r.ok else { return "(\(r.message))" }
        return r.out.trimmingCharacters(in: .newlines)
    }

    /// Opens the session in a new Terminal window: attaches (taking it over from any other window),
    /// creates it in `directory` if it never existed, or offers to restore it if it ended.
    func attach(session name: String, directory: String = "~", title: String? = nil) {
        TerminalLauncher.open(host: host, socket: socketPath,
                              remoteCommand: ScreenCommands.open(name: name, directory: directory),
                              tag: name, title: title, session: true)
    }

    /// The Terminal buttons: a new screen session (shell-1, shell-2, …) that outlives the window and shows
    /// up in the Sessions tab. Falls back to a plain shell if the helper isn't on the desktop yet.
    func openShell() {
        let cmd = ScreenCommands.newShell()
        let remote = screenReady == true ? cmd : "if [ -f \(ScreenCommands.helper) ]; then \(cmd); else exec \"$SHELL\" -l; fi"
        TerminalLauncher.open(host: host, socket: socketPath, remoteCommand: remote,
                              tag: "shell-\(Int(Date().timeIntervalSince1970))", session: true)
        Task { try? await Task.sleep(for: .seconds(3)); await refreshSessions() }
    }

    // MARK: Mount

    func refreshMount(label: String) async {
        mounted = await Mounts.isMounted(Mounts.mountPoint(label: label))
    }

    func setMount(_ on: Bool, label: String) async {
        busy = true
        defer { busy = false }
        let err = on ? await Mounts.mount(host: host, label: label) : await Mounts.unmount(label: label)
        mountError = err
        await refreshMount(label: label)
    }
}

struct RemoteError: Error {
    var message: String
}
