import CryptoKit
import Foundation

/// Builders for ssh argument arrays. Arguments are passed to `Process` directly (never via a local
/// shell). Every forward binds loopback explicitly on both ends; GatewayPorts is never requested.
public enum SSHArgs {
    public static let common: [String] = [
        "-o", "BatchMode=yes",          // fail instead of prompting; the app has no TTY
        "-o", "ConnectTimeout=20",
        // Record a new desktop's host key on first connect; a key that later changes is still refused.
        "-o", "StrictHostKeyChecking=accept-new",
    ]

    /// Long-lived control connection owned by the app.
    public static func master(host: String, socket: String) -> [String] {
        ["-M", "-N", "-S", socket,
         "-o", "ControlPersist=no",
         "-o", "ServerAliveInterval=15",
         "-o", "ServerAliveCountMax=3"] + common + [host]
    }

    /// `-O check|exit` against the control socket.
    public static func control(_ op: String, host: String, socket: String) -> [String] {
        ["-S", socket, "-O", op, host]
    }

    /// `-L 127.0.0.1:mac:localhost:dsk` or `-R 127.0.0.1:dsk:localhost:mac`
    public static func forwardSpec(_ f: PortForward) -> [String] {
        switch f.direction {
        case .desktopToMac: return ["-L", "127.0.0.1:\(f.macPort):localhost:\(f.desktopPort)"]
        case .macToDesktop: return ["-R", "127.0.0.1:\(f.desktopPort):localhost:\(f.macPort)"]
        }
    }

    /// Mac side of a peer link: `127.0.0.1:port` on the Mac → the desktop's own sshd.
    public static func peerLocalForward(port: Int) -> [String] { ["-L", "127.0.0.1:\(port):localhost:22"] }

    /// Desktop side of a peer link: `127.0.0.1:port` on the desktop → `127.0.0.1:port` on the Mac.
    public static func peerRemoteForward(port: Int) -> [String] { ["-R", "127.0.0.1:\(port):127.0.0.1:\(port)"] }

    /// `-O forward|cancel` with an explicit forward spec.
    public static func controlForward(_ op: String, spec: [String], host: String, socket: String) -> [String] {
        ["-S", socket, "-O", op] + spec + [host]
    }

    /// `op` is `forward` or `cancel`.
    public static func forwardOp(_ op: String, _ f: PortForward, host: String, socket: String) -> [String] {
        ["-S", socket, "-O", op] + forwardSpec(f) + [host]
    }

    /// Run a non-interactive remote command, reusing the control connection when it exists
    /// (ssh falls back to a fresh connection if the socket is missing).
    public static func exec(_ remoteCommand: String, host: String, socket: String) -> [String] {
        ["-S", socket, "-T"] + common + [host, remoteCommand]
    }
}

/// Remote commands for GNU screen sessions, through DeskLink's helper script `dl-screen`
/// (scripts/desktop/dl-screen), which DeskLink installs at ~/.desklink/bin on each desktop.
public enum ScreenCommands {
    public static let helper = "~/.desklink/bin/dl-screen"
    static let run = "bash \(helper)"

    /// Installs (or updates) the helper when its contents differ (compared by SHA-256), then makes sure
    /// screen exists. Prints `ok` or `missing:<reason>` on the last line.
    public static func install(script: String) -> String {
        let data = Data(script.utf8)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let b64 = data.base64EncodedString()
        return "mkdir -p ~/.desklink/bin && chmod 700 ~/.desklink ~/.desklink/bin && "
            + "{ [ \"$(sha256sum \(helper) 2>/dev/null | cut -d' ' -f1)\" = \(sha) ] || "
            + "{ printf %s \(shellQuote(b64)) | base64 -d > \(helper).new && chmod 700 \(helper).new && mv \(helper).new \(helper); }; } && "
            + "\(run) ensure"
    }

    public static let list = "\(run) list"
    public static let snapshot = "\(run) snapshot"

    /// Starts a detached shell in `directory`; a command is typed into it (as if you typed it), so when it
    /// finishes you're left at a prompt with its output on screen.
    public static func new(name: String, directory: String = "~", command: String?) -> String {
        var s = "\(run) new \(shellQuote(name)) \(shellQuote(directory))"
        if let c = command?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty {
            s += " " + shellQuote(Data(c.utf8).base64EncodedString())
        }
        return s
    }

    public static func capture(name: String, lines: Int = 60) -> String {
        "\(run) capture \(shellQuote(name)) \(lines)"
    }

    public static func kill(name: String) -> String { "\(run) kill \(shellQuote(name))" }
    public static func forget(name: String) -> String { "\(run) forget \(shellQuote(name))" }
    public static func rename(from old: String, to new: String) -> String {
        "\(run) rename \(shellQuote(old)) \(shellQuote(new))"
    }

    /// Interactive (Terminal): a new screen session `shell-N` (first free N) in `directory`.
    public static func newShell(directory: String = "~") -> String {
        "\(run) shell \(shellQuote(directory))"
    }

    /// Interactive (Terminal): attach (detaching it elsewhere), create it in `directory` if it never
    /// existed, or, if it ended, show its saved output and offer a new shell / resuming Claude.
    public static func open(name: String, directory: String = "~") -> String {
        "\(run) open \(shellQuote(name)) \(shellQuote(directory))"
    }
}

/// A screen session on a desktop, running or ended (ended = the session is gone but DeskLink saved
/// its output, e.g. before a reboot).
public struct ScreenSession: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var running: Bool
    /// Created (running) or last saved (ended).
    public var date: Date?
    public var attached: Bool
    /// Claude Code is running in it (or was, for an ended session).
    public var claude: Bool
    /// Folder of an ended session's shell.
    public var directory: String?

    public init(name: String, running: Bool, date: Date?, attached: Bool, claude: Bool, directory: String? = nil) {
        self.name = name; self.running = running; self.date = date; self.attached = attached
        self.claude = claude; self.directory = directory
    }

    public static func parse(_ output: String) -> [ScreenSession] {
        output.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 5, Validate.sessionName(p[1]) else { return nil }
            let date = Double(p[2]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            switch p[0] {
            case "L": return ScreenSession(name: p[1], running: true, date: date, attached: p[3] == "1", claude: p[4] == "1")
            case "E": return ScreenSession(name: p[1], running: false, date: date, attached: false, claude: p[3] == "1",
                                           directory: p[4].isEmpty ? nil : p[4])
            default: return nil
            }
        }
    }
}

/// Listening TCP ports on a desktop (`ss -ltnp`, falling back to `netstat -ltn`).
public struct ListeningPort: Identifiable, Hashable, Sendable {
    public var id: String { "\(address):\(port)" }
    public var address: String
    public var port: Int
    public var process: String?

    public var isLoopback: Bool {
        address.hasPrefix("127.") || address == "[::1]" || address == "::1"
    }

    public static let command =
        "PATH=$PATH:/usr/sbin:/sbin; if command -v ss >/dev/null 2>&1; then ss -ltnp 2>/dev/null | awk 'NR>1{print $4\" \"$6}'; else netstat -ltn 2>/dev/null | awk 'NR>2{print $4}'; fi"

    public static func parse(_ output: String) -> [ListeningPort] {
        var seen = Set<String>()
        var result: [ListeningPort] = []
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard let local = fields.first, let colon = local.lastIndex(of: ":"),
                  let port = Int(local[local.index(after: colon)...]) else { continue }
            let address = String(local[..<colon])
            var process: String?
            if fields.count > 1, let r = fields[1].range(of: "((\"") {
                let rest = fields[1][r.upperBound...]
                if let end = rest.firstIndex(of: "\"") { process = String(rest[..<end]) }
            }
            let lp = ListeningPort(address: address, port: port, process: process)
            if seen.insert(lp.id).inserted { result.append(lp) }
        }
        return result.sorted { ($0.port, $0.address) < ($1.port, $1.address) }
    }
}

public enum SSHFSArgs {
    public static func mount(host: String, mountPoint: String, volumeName: String) -> [String] {
        ["\(host):", mountPoint, "-o",
         "reconnect,ServerAliveInterval=15,ServerAliveCountMax=3,StrictHostKeyChecking=accept-new,follow_symlinks,volname=\(volumeName)"]
    }

    /// True if `mount` output lists `path` as a mount point.
    public static func isMounted(path: String, mountOutput: String) -> Bool {
        mountOutput.split(separator: "\n").contains { $0.contains(" on \(path) (") }
    }
}

/// Contents of the `.command` file Terminal.app runs for Attach / Open shell.
public func terminalScript(host: String, socket: String, remoteCommand: String?, title: String? = nil) -> String {
    var cmd = "exec /usr/bin/ssh -o StrictHostKeyChecking=accept-new -S \(shellQuote(socket)) -t \(shellQuote(host))"
    if let r = remoteCommand { cmd += " \(shellQuote(r))" }
    return "#!/bin/zsh\nprintf '\\e]0;%s\\a' \(shellQuote(title ?? host))\n\(cmd)\n"
}
