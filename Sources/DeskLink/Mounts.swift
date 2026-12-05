import AppKit
import DeskLinkCore
import Foundation

enum Mounts {
    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("DeskLink", isDirectory: true)
    }

    static func mountPoint(label: String) -> String {
        root.appendingPathComponent(label, isDirectory: true).path
    }

    /// FUSE-T's sshfs (or any sshfs) on the usual install paths.
    static var sshfsPath: String? {
        ["/usr/local/bin/sshfs", "/opt/homebrew/bin/sshfs"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func isMounted(_ path: String) async -> Bool {
        let r = await ProcessRunner.run("/sbin/mount", [], timeout: 5)
        return SSHFSArgs.isMounted(path: path, mountOutput: r.out)
    }

    /// Returns an error message, or nil on success.
    static func mount(host: String, label: String) async -> String? {
        guard let sshfs = sshfsPath else {
            return "sshfs is not installed. Install FUSE-T + sshfs from an approved source, then try again."
        }
        let path = mountPoint(label: label)
        if await isMounted(path) { return nil }
        do {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        } catch {
            return "Could not create \(path): \(error.localizedDescription)"
        }
        let r = await ProcessRunner.run(sshfs, SSHFSArgs.mount(host: host, mountPoint: path, volumeName: label), timeout: 45)
        if await isMounted(path) { return nil }
        return r.ok ? "Mount did not appear at \(path)" : r.message
    }

    static func unmount(label: String) async -> String? {
        let path = mountPoint(label: label)
        guard await isMounted(path) else { return nil }
        var r = await ProcessRunner.run("/sbin/umount", [path], timeout: 20)
        if !r.ok {
            r = await ProcessRunner.run("/usr/sbin/diskutil", ["unmount", "force", path], timeout: 20)
        }
        return await isMounted(path) ? "Unmount failed: \(r.message)" : nil
    }

    static func reveal(label: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: mountPoint(label: label)))
    }
}

enum TerminalLauncher {
    /// Writes a small `.command` script and opens it in Terminal.app.
    ///
    /// `session: true` is for screen sessions (terminals, project terminals, Terminal-button shells): the
    /// window gets the "DeskLink" Terminal profile, which doesn't ask before closing, so closing the
    /// window simply detaches. That needs Terminal scripting (a one-time "control Terminal" permission);
    /// if it's refused, the window opens normally and Terminal asks as usual.
    static func open(host: String, socket: String, remoteCommand: String?, tag: String, title: String? = nil,
                     session: Bool = false) {
        let dir = ConfigStore.directory.appendingPathComponent("launch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let safeTag = tag.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let file = dir.appendingPathComponent("\(defaultLabel(forHost: host))-\(safeTag).command")
        let script = terminalScript(host: host, socket: socket, remoteCommand: remoteCommand, title: title)
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch { return }
        if session, openWithProfile(file) { return }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    static let profileName = "DeskLink"
    /// Programs Terminal may close without asking in DeskLink windows: what those windows run (the screen
    /// session itself keeps going on the desktop).
    static let cleanCommands = ["ssh", "screen", "zsh", "bash", "login"]

    private static func appleScript(_ source: String) -> NSAppleEventDescriptor? {
        var err: NSDictionary?
        let r = NSAppleScript(source: source)?.executeAndReturnError(&err)
        return err == nil ? r : nil
    }

    private static func asString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Creates the DeskLink profile if it's missing: a copy of your default profile (so it looks the same)
    /// that doesn't ask before closing windows running ssh/screen. Terminal imports it from a .terminal
    /// file, which opens one window; that window is closed again.
    private static func ensureProfile() -> Bool {
        let exists = appleScript("tell application \"Terminal\" to exists settings set \(asString(profileName))")
        if exists?.booleanValue == true {
            _ = appleScript("tell application \"Terminal\" to set clean commands of settings set \(asString(profileName)) to {\(cleanCommands.map(asString).joined(separator: ", "))}")
            return true
        }
        guard exists != nil else { return false }  // scripting refused
        let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.apple.Terminal.plist")
        guard let dict = NSDictionary(contentsOf: prefs),
              let base = (dict["Default Window Settings"] as? String) ?? Optional("Basic"),
              var profile = (dict["Window Settings"] as? [String: Any])?[base] as? [String: Any] else { return false }
        profile["name"] = profileName
        profile["type"] = "Window Settings"
        let file = ConfigStore.directory.appendingPathComponent("\(profileName).terminal")
        guard (profile as NSDictionary).write(to: file, atomically: true) else { return false }
        NSWorkspace.shared.open(file)
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            if appleScript("tell application \"Terminal\" to exists settings set \(asString(profileName))")?.booleanValue == true { break }
        }
        _ = appleScript("""
            tell application "Terminal"
              set clean commands of settings set \(asString(profileName)) to {\(cleanCommands.map(asString).joined(separator: ", "))}
              repeat with w in windows
                try
                  if name of current settings of selected tab of w is \(asString(profileName)) and busy of selected tab of w is false then close w saving no
                end try
              end repeat
            end tell
            """)
        return appleScript("tell application \"Terminal\" to exists settings set \(asString(profileName))")?.booleanValue == true
    }

    private static func openWithProfile(_ file: URL) -> Bool {
        guard ensureProfile() else { return false }
        let r = appleScript("""
            tell application "Terminal"
              activate
              set t to do script "exec " & quoted form of \(asString(file.path))
              try
                set current settings of t to settings set \(asString(profileName))
              end try
            end tell
            """)
        return r != nil
    }

    /// Runs a local command interactively in Terminal (e.g. an `ssh` login that asks for a passphrase).
    static func openLocal(command: String, shell: String, tag: String, env: [String: String]) {
        let dir = ConfigStore.directory.appendingPathComponent("launch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let safeTag = tag.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let file = dir.appendingPathComponent("plugin-\(safeTag).command")
        let exports = env.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shellQuote($0.value))" }.joined(separator: "\n")
        let bin = shell == "bash" ? "/bin/bash" : "/bin/zsh"
        let script = "#!\(bin)\n\(exports)\nprintf '\\e]0;%s\\a' \(shellQuote(tag))\n\(command)\n"
        do {
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch { return }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}
