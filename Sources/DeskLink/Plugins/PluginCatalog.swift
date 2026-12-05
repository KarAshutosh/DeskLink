import DeskLinkCore
import Foundation

/// The plugin catalog: the scripts in the repository's `plugins/` folder, bundled into the app at
/// `Contents/Resources/plugins`. Nothing is installed automatically; the Plugins page lists them
/// with Install / Update buttons, and installing copies a script into the plugins folder.
/// Set DESKLINK_PLUGIN_CATALOG to use another folder (for example the repo's `plugins/` while
/// writing one).
struct CatalogPlugin: Identifiable, Hashable {
    /// File name, e.g. `desktop-health.sh`; the installed copy uses the same name.
    var id: String
    var url: URL
    var text: String
    var manifest: PluginManifest
}

enum PluginCatalog {
    static var directory: URL? {
        if let o = ProcessInfo.processInfo.environment["DESKLINK_PLUGIN_CATALOG"], !o.isEmpty {
            return URL(fileURLWithPath: (o as NSString).expandingTildeInPath, isDirectory: true)
        }
        return Bundle.main.resourceURL?.appendingPathComponent("plugins", isDirectory: true)
    }

    static func load() -> [CatalogPlugin] {
        guard let dir = directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles])
        else { return [] }
        return urls
            .filter { ["sh", "zsh", "bash"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let m = PluginManifest.parse(text, fallbackName: url.deletingPathExtension().lastPathComponent)
                return CatalogPlugin(id: url.lastPathComponent, url: url, text: text, manifest: m)
            }
            .sorted { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }
}

/// The starter script behind "New Plugin…".
enum PluginTemplate {
    static func template(name: String, target: PluginManifest.Target) -> String {
        let shell = target == .mac ? "zsh" : "bash"
        let body = target == .mac
            ? "echo \"Hello from $(hostname -s)\"\ndate '+%a %d %b %H:%M'"
            : "echo \"$(hostname -s): $(uptime -p)\""
        return """
        #!/bin/\(shell)
        # @name     \(name)
        # @icon     puzzlepiece.extension
        # @about    What this plugin does.
        # @target   \(target.rawValue)
        # @refresh  0
        # @button   Say hi | run | echo "hi from $DESKLINK_TARGET"
        # @button   Open a shell | terminal | $SHELL -l
        #
        # The script body below runs on \(target == .mac ? "this Mac" : "the chosen desktop") and its output fills the display.
        # Exit 0 = normal, 2 = warning (amber), anything else = error (red).
        # Buttons: "Label | run | command" shows output here; "terminal" opens Terminal; add ",confirm" to ask first.
        # Environment: DESKLINK_PLUGIN, DESKLINK_TARGET, DESKLINK_HOST and DESKLINK_LABEL (desktop plugins).

        \(body)

        """
    }
}
