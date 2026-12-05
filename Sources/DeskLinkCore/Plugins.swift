import Foundation

/// A plugin is a normal bash/zsh script with `# @key value` header lines:
///
///     #!/bin/zsh
///     # @name     Mac disk
///     # @icon     internaldrive                 (SF Symbol)
///     # @about    Free space on this Mac
///     # @target   mac                           (mac | desktop)
///     # @refresh  300                           (seconds; 0 = only when you click Refresh)
///     # @display  yes                           (no = buttons only; the script body is never run)
///     # @button   Open Storage settings | run | open "x-apple.systempreferences:com.apple.settings.Storage"
///     # @button   Clear cache | run,confirm | rm -rf ~/.cache/foo
///
/// The script body's output fills the display area. Button modes: `run` (output goes to the display),
/// `terminal` (interactive, opens Terminal), plus optional `confirm` (ask first) and `mac` (run on this Mac
/// even for a desktop plugin; `$DESKLINK_HOST` names the desktop) flags.
public struct PluginManifest: Hashable, Sendable {
    public enum Target: String, Sendable { case mac, desktop }

    public struct Button: Hashable, Sendable, Identifiable {
        public var id: String { label }
        public var label: String
        public var terminal: Bool
        public var confirm: Bool
        /// Run on this Mac even when the plugin targets a desktop (DESKLINK_HOST names the desktop).
        public var onMac: Bool
        public var command: String
    }

    public var name: String
    public var icon: String
    public var about: String
    public var target: Target
    public var refresh: Int
    public var display: Bool
    public var shell: String
    public var buttons: [Button]
    public var warnings: [String]

    public static func parse(_ text: String, fallbackName: String) -> PluginManifest {
        var m = PluginManifest(name: fallbackName, icon: "puzzlepiece.extension", about: "", target: .mac,
                               refresh: 0, display: true, shell: "zsh", buttons: [], warnings: [])
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let first = lines.first, first.hasPrefix("#!") {
            m.shell = first.contains("bash") ? "bash" : "zsh"
        }
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("# @") else { continue }
            let body = line.dropFirst(3)
            let key = body.prefix { !$0.isWhitespace }.lowercased()
            let value = body.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            switch key {
            case "name": if !value.isEmpty { m.name = value }
            case "icon": if !value.isEmpty { m.icon = value }
            case "about": m.about = value
            case "target":
                if let t = Target(rawValue: value.lowercased()) { m.target = t }
                else { m.warnings.append("Unknown target “\(value)”; using mac.") }
            case "refresh": m.refresh = max(0, Int(value) ?? 0)
            case "display": m.display = !["no", "false", "0", "off"].contains(value.lowercased())
            case "button":
                let parts = value.split(separator: "|", maxSplits: 2).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 3, !parts[0].isEmpty, !parts[2].isEmpty else {
                    m.warnings.append("Button needs “Label | mode | command”: \(value)")
                    continue
                }
                let flags = Set(parts[1].lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                if !flags.isSubset(of: ["run", "terminal", "confirm", "mac"]) {
                    m.warnings.append("Unknown button mode “\(parts[1])”.")
                }
                guard !m.buttons.contains(where: { $0.label == parts[0] }) else {
                    m.warnings.append("Duplicate button “\(parts[0])”.")
                    continue
                }
                m.buttons.append(Button(label: parts[0], terminal: flags.contains("terminal"),
                                        confirm: flags.contains("confirm"), onMac: flags.contains("mac"),
                                        command: parts[2]))
            default:
                m.warnings.append("Unknown header “@\(key)”.")
            }
        }
        return m
    }
}

/// Strips ANSI escape sequences (colors, cursor moves) so output reads cleanly in the display area.
public func stripANSI(_ s: String) -> String {
    s.replacingOccurrences(of: #"\x{1B}\[[0-9;?]*[ -/]*[@-~]|\x{1B}\][^\x{07}]*\x{07}"#, with: "",
                           options: .regularExpression)
}

/// Remote command that runs a script with the plugin's shell, falling back to bash if zsh is missing.
public func remoteScriptCommand(_ script: String, shell: String, env: [String: String]) -> String {
    let exports = env.sorted { $0.key < $1.key }.map { "\($0.key)=\(shellQuote($0.value))" }.joined(separator: " ")
    let sh = shell == "zsh" ? "$(command -v zsh || command -v bash)" : "bash"
    return "\(exports.isEmpty ? "" : "export \(exports); ")\(sh) -c \(shellQuote(script))"
}
