import Foundation

/// Input validation. Everything that ends up on an ssh/screen/sshfs command line passes through here,
/// so values can never start with `-` (option injection) or carry shell metacharacters.
public enum Validate {
    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    /// DNS-style hostname; first character must be alphanumeric.
    public static func host(_ s: String) -> Bool {
        s.count <= 253 && matches(s, #"^[A-Za-z0-9][A-Za-z0-9.-]*$"#)
    }

    /// Used as a folder name and Finder volume name.
    public static func label(_ s: String) -> Bool {
        matches(s, #"^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$"#)
    }

    /// screen session names. No `.` (screen names sessions `PID.NAME`) or other shell-special characters.
    public static func sessionName(_ s: String) -> Bool {
        matches(s, #"^[A-Za-z0-9_-]{1,64}$"#)
    }

    /// What a typed name becomes as a session name: spaces and other characters turn into `-`,
    /// repeated dashes collapse, at most 64 characters. "My API server" → "My-API-server".
    public static func sessionNameSuggestion(_ s: String) -> String {
        let mapped = s.trimmingCharacters(in: .whitespaces).map { c -> Character in
            c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "-") ? c : "-"
        }
        let collapsed = String(mapped).reduce(into: "") { r, c in if !(c == "-" && r.hasSuffix("-")) { r.append(c) } }
        return String(collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(64))
    }

    /// Mac-side ports: unprivileged only (the app does not run as root).
    public static func macPort(_ p: Int) -> Bool { (1024...65535).contains(p) }

    public static func desktopPort(_ p: Int) -> Bool { (1...65535).contains(p) }
}

/// POSIX single-quote escaping for strings handed to a remote or local shell.
public func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// `devbox-1.example.com` → `devbox-1` (the first part of the hostname).
public func defaultLabel(forHost host: String) -> String {
    var s = host
    if let dot = s.firstIndex(of: ".") { s = String(s[..<dot]) }
    let cleaned = s.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }
    var out = String(cleaned.prefix(40))
    while out.first == "-" || out.first == "_" { out.removeFirst() }
    return out.isEmpty ? "desktop" : out
}

/// Port lists typed by the user: `8080`, `3000, 5173`, `8080-8085`, or a mix, separated by commas or spaces.
public enum PortList {
    public static let maxPorts = 64

    /// Ports in the order typed, without duplicates, or a message saying what's wrong.
    public static func parse(_ text: String) -> Result<[Int], PortListError> {
        let tokens = text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
        guard !tokens.isEmpty else { return .failure(.init("Enter a port, a list (3000, 5173) or a range (8080-8085).")) }
        var out: [Int] = [], seen = Set<Int>()
        for t in tokens {
            let parts = t.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            let range: ClosedRange<Int>
            if parts.count == 1, let p = Int(parts[0]) { range = p...p }
            else if parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) {
                guard a <= b else { return .failure(.init("“\(t)”: the range must go from low to high.")) }
                range = a...b
            } else { return .failure(.init("“\(t)” isn't a port or a range like 8080-8085.")) }
            guard Validate.desktopPort(range.lowerBound), Validate.desktopPort(range.upperBound) else {
                return .failure(.init("“\(t)”: ports go from 1 to 65535."))
            }
            guard range.count <= maxPorts else { return .failure(.init("“\(t)” is \(range.count) ports; add at most \(maxPorts) at a time.")) }
            for p in range where !seen.contains(p) { seen.insert(p); out.append(p) }
            guard out.count <= maxPorts else { return .failure(.init("That's more than \(maxPorts) ports; add at most \(maxPorts) at a time.")) }
        }
        return .success(out)
    }
}

public struct PortListError: Error, Equatable, Sendable {
    public let message: String
    public init(_ m: String) { message = m }
}
