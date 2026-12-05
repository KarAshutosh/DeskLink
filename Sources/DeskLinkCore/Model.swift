import Foundation

public enum ForwardDirection: String, Codable, CaseIterable, Sendable {
    /// `ssh -L`: a port on the desktop shows up on the Mac.
    case desktopToMac
    /// `ssh -R`: a port on the Mac shows up on the desktop.
    case macToDesktop

    public var title: String {
        switch self {
        case .desktopToMac: return "Desktop → Mac"
        case .macToDesktop: return "Mac → Desktop"
        }
    }
}

public struct PortForward: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var direction: ForwardDirection
    public var macPort: Int
    public var desktopPort: Int
    public var label: String
    /// Desired state. Whether it is actually active is runtime state.
    public var enabled: Bool

    public init(id: UUID = UUID(), direction: ForwardDirection, macPort: Int, desktopPort: Int,
                label: String = "", enabled: Bool = true) {
        self.id = id
        self.direction = direction
        self.macPort = macPort
        self.desktopPort = desktopPort
        self.label = label
        self.enabled = enabled
    }

    public var summary: String {
        switch direction {
        case .desktopToMac: return "desktop:\(desktopPort) → mac:\(macPort)"
        case .macToDesktop: return "mac:\(macPort) → desktop:\(desktopPort)"
        }
    }
}

public struct Desktop: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var host: String
    public var label: String
    public var forwards: [PortForward]
    public var mountEnabled: Bool
    public var autoConnect: Bool
    /// Loopback port other desktops use to reach this one through the Mac (see Peers).
    public var peerPort: Int?

    public init(id: UUID = UUID(), host: String, label: String? = nil, forwards: [PortForward] = [],
                mountEnabled: Bool = false, autoConnect: Bool = true, peerPort: Int? = nil) {
        self.id = id
        self.host = host
        self.label = label ?? defaultLabel(forHost: host)
        self.forwards = forwards
        self.mountEnabled = mountEnabled
        self.autoConnect = autoConnect
        self.peerPort = peerPort
    }

    enum CodingKeys: String, CodingKey { case id, host, label, forwards, mountEnabled, autoConnect, peerPort }

    // Tolerant decoding so older/hand-edited config files still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        host = try c.decode(String.self, forKey: .host)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? defaultLabel(forHost: host)
        forwards = try c.decodeIfPresent([PortForward].self, forKey: .forwards) ?? []
        mountEnabled = try c.decodeIfPresent(Bool.self, forKey: .mountEnabled) ?? false
        autoConnect = try c.decodeIfPresent(Bool.self, forKey: .autoConnect) ?? true
        peerPort = try c.decodeIfPresent(Int.self, forKey: .peerPort)
    }
}

/// A terminal in a project: a screen session on one desktop, opened in its own Terminal window.
public struct ProjectTerminal: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var desktopID: UUID
    /// Folder the session starts in (`~` allowed).
    public var directory: String
    /// The screen session's name on the desktop; fixed when the terminal is added.
    public var sessionName: String

    public init(id: UUID = UUID(), name: String, desktopID: UUID, directory: String, sessionName: String) {
        self.id = id; self.name = name; self.desktopID = desktopID; self.directory = directory; self.sessionName = sessionName
    }
}

/// A named set of terminals across one or more desktops ("the things I'm working on").
public struct Project: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var terminals: [ProjectTerminal]

    public init(id: UUID = UUID(), name: String, terminals: [ProjectTerminal] = []) {
        self.id = id; self.name = name; self.terminals = terminals
    }

    /// Session name for a new terminal: `p-<project>-<terminal>`, made unique against `taken`.
    public static func sessionName(project: String, terminal: String, taken: Set<String>) -> String {
        func slug(_ s: String, _ max: Int) -> String {
            let t = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
                .reduce(into: "") { r, c in if !(c == "-" && r.hasSuffix("-")) { r.append(c) } }
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                .filter { $0.isASCII }
            return String((t.isEmpty ? "x" : t).prefix(max))
        }
        let base = "p-\(slug(project, 24))-\(slug(terminal, 24))"
        var name = base, i = 2
        while taken.contains(name) { name = "\(base)-\(i)"; i += 1 }
        return name
    }
}

public struct AppConfig: Codable, Sendable {
    public var desktops: [Desktop]
    public var projects: [Project]

    public init(desktops: [Desktop], projects: [Project] = []) { self.desktops = desktops; self.projects = projects }

    private enum CodingKeys: String, CodingKey { case desktops, projects }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desktops = try c.decode([Desktop].self, forKey: .desktops)
        projects = (try? c.decodeIfPresent([Project].self, forKey: .projects)) ?? []
    }

    /// A first launch starts with no desktops; add them with + in the sidebar.
    public static let seed = AppConfig(desktops: [])

    /// Drops entries whose values fail validation (e.g. a hand-edited config file).
    public func sanitized() -> AppConfig {
        var seenLabels = Set<String>()
        var usedPorts = Set<Int>()
        let ok = desktops.compactMap { d -> Desktop? in
            guard Validate.host(d.host), Validate.label(d.label), !seenLabels.contains(d.label) else { return nil }
            seenLabels.insert(d.label)
            var d = d
            d.forwards = d.forwards.filter { Validate.macPort($0.macPort) && Validate.desktopPort($0.desktopPort) }
            if let p = d.peerPort, !Peers.portRange.contains(p) || usedPorts.contains(p) { d.peerPort = nil }
            if let p = d.peerPort { usedPorts.insert(p) }
            return d
        }
        let ids = Set(ok.map(\.id))
        var sessions = Set<String>()
        let projects = projects.map { p -> Project in
            var p = p
            p.terminals = p.terminals.filter { t in
                guard ids.contains(t.desktopID), Validate.sessionName(t.sessionName),
                      !sessions.contains("\(t.desktopID)/\(t.sessionName)") else { return false }
                sessions.insert("\(t.desktopID)/\(t.sessionName)")
                return true
            }
            return p
        }
        return AppConfig(desktops: ok, projects: projects)
    }
}

public enum ConfigStore {
    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeskLink", isDirectory: true)
    }

    public static var fileURL: URL { directory.appendingPathComponent("config.json") }

    public static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .seed
        }
        return cfg.sanitized()
    }

    public static func save(_ cfg: AppConfig) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(cfg) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
