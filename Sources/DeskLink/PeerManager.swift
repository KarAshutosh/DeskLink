import DeskLinkCore
import Foundation
import Observation

/// Keeps desktop-to-desktop links routed through the Mac in line with which desktops are connected.
/// See `Peers` for the shape. Everything binds loopback; peers authenticate with their own SSH
/// keys and verify host keys taken from this Mac's known_hosts.
@MainActor
@Observable
final class PeerManager {
    unowned let app: AppModel
    var enabled = UserDefaults.standard.object(forKey: "peers.enabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "peers.enabled")
            Task { enabled ? await sync() : await teardown() }
        }
    }
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var hostKeys: [String: [String]] = [:]

    init(app: AppModel) {
        self.app = app
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                await self?.sync()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func alias(_ d: Desktop) -> String { d.label }

    private func keys(for host: String, _ c: DesktopController) async -> [String] {
        if let k = hostKeys[host], !k.isEmpty { return k }
        let g = await ProcessRunner.run("/usr/bin/ssh", ["-G", "--", host], timeout: 10)
        var k: [String] = []
        for name in Peers.knownHostsNames(host: host, sshConfig: g.ok ? g.out : "") where k.isEmpty {
            let r = await ProcessRunner.run("/usr/bin/ssh-keygen", ["-F", name], timeout: 10)
            k = Peers.keyLines(fromKnownHostsLookup: r.out)
        }
        // The Mac usually knows one key type, but peers may be offered another (rclone's SSH library
        // asks for ECDSA before Ed25519 and fails on a known host with a different type). Add the
        // desktop's other host keys, read over the connection already verified against known_hosts.
        if !k.isEmpty {
            let r = await c.exec("cat /etc/ssh/ssh_host_*_key.pub 2>/dev/null", timeout: 10)
            k = Peers.mergeHostKeys(known: k, reported: Peers.keyLines(fromPublicKeys: r.out))
            hostKeys[host] = k
        }
        return k
    }

    nonisolated static func log(_ line: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DeskLink", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("peers.log")
        let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }

    @ObservationIgnored private var applying: Set<UUID> = []

    func sync() async {
        guard enabled, !syncing else { return }
        syncing = true
        defer { syncing = false }

        let connected = app.desktops.compactMap { d -> (Desktop, DesktopController)? in
            guard let c = app.controller(d.id), c.state.isConnected, d.peerPort != nil else { return nil }
            return (d, c)
        }
        // 1. Mac-side forward to each connected desktop's sshd.
        for (d, c) in connected where !c.peerLocalActive {
            let r = await c.control("forward", spec: SSHArgs.peerLocalForward(port: d.peerPort!))
            if r.ok { c.peerLocalActive = true; Self.log("mac → \(d.label): forward 127.0.0.1:\(d.peerPort!) up") }
            else { Self.log("mac → \(d.label): forward 127.0.0.1:\(d.peerPort!) FAILED: \(r.message)") }
        }
        var exposed: [(Desktop, [String])] = []
        for (d, c) in connected where c.peerLocalActive {
            let k = await keys(for: d.host, c)
            if k.isEmpty { Self.log("\(d.label): no host key in the Mac's known_hosts; not shared with other desktops") }
            else { exposed.append((d, k)) }
        }

        // 2. On each connected desktop, forward and mount every other exposed desktop. Each desktop is
        //    handled on its own, so a slow one never holds up the rest.
        for (b, cb) in connected where !applying.contains(b.id) {
            let peers = exposed.filter { $0.0.id != b.id }
            applying.insert(b.id)
            Task { [weak self] in
                await self?.apply(b, cb, peers: peers)
                self?.applying.remove(b.id)
            }
        }
    }

    private func apply(_ b: Desktop, _ cb: DesktopController, peers: [(Desktop, [String])]) async {
        let wantPorts = Set(peers.map { $0.0.peerPort! })
        for p in wantPorts.subtracting(cb.peerRemotePorts) {
            let r = await cb.control("forward", spec: SSHArgs.peerRemoteForward(port: p))
            if r.ok { cb.peerRemotePorts.insert(p) }
            else { Self.log("\(b.label): remote forward \(p) FAILED: \(r.message)") }
        }
        for p in cb.peerRemotePorts.subtracting(wantPorts) {
            _ = await cb.control("cancel", spec: SSHArgs.peerRemoteForward(port: p))
            cb.peerRemotePorts.remove(p)
        }
        let specs = peers.filter { cb.peerRemotePorts.contains($0.0.peerPort!) }
            .map { PeerSpec(alias: alias($0.0), host: $0.0.host, port: $0.0.peerPort!, keys: $0.1) }
        let names = Set(specs.map(\.alias))
        // Re-apply when the peer set changes, and every few minutes to remount after a hiccup.
        let stale = cb.peerAppliedAt.map { Date().timeIntervalSince($0) > 180 } ?? true
        guard cb.peerApplied != names || stale else { return }
        let r = await cb.exec(remoteScriptCommand(Peers.applyScript(specs), shell: "bash", env: [:]), timeout: 180)
        let parsed = Peers.parseApply(r.out)
        var status: [String: String] = [:]
        for n in parsed.mounted { status[n] = "mounted" }
        for n in parsed.sshOnly { status[n] = "ssh" }
        for (n, e) in parsed.failed { status[n] = e.isEmpty ? "failed" : e }
        if !r.ok && status.isEmpty { status["all"] = r.message }
        cb.peerStatus = status
        cb.peerApplied = names
        cb.peerAppliedAt = Date()
        Self.log("\(b.label): peers [\(names.sorted().joined(separator: ", "))] → \(status.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
    }

    /// Unmount peers everywhere and drop the forwards (linking switched off).
    func teardown() async {
        for d in app.desktops {
            guard let c = app.controller(d.id), c.state.isConnected else { continue }
            _ = await c.exec(remoteScriptCommand(Peers.unmountAllScript, shell: "bash", env: [:]), timeout: 60)
            for p in c.peerRemotePorts { _ = await c.control("cancel", spec: SSHArgs.peerRemoteForward(port: p)) }
            if c.peerLocalActive, let port = d.peerPort {
                _ = await c.control("cancel", spec: SSHArgs.peerLocalForward(port: port))
            }
            c.resetPeers()
        }
    }

    /// Synchronous best-effort unmount before quitting (the tunnels die with the app).
    func unmountAllBlocking() {
        let targets = app.desktops.compactMap { d -> (String, String)? in
            guard let c = app.controller(d.id), c.state.isConnected, c.peerApplied?.isEmpty == false else { return nil }
            return (c.host, c.socketPath)
        }
        let group = DispatchGroup()
        for (host, socket) in targets {
            group.enter()
            DispatchQueue.global().async {
                _ = ProcessRunner.runBlocking("/usr/bin/ssh",
                    SSHArgs.exec(remoteScriptCommand(Peers.unmountAllScript, shell: "bash", env: [:]), host: host, socket: socket),
                    timeout: 6)
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 8)
    }
}
