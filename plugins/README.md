# DeskLink plugin catalog

Every script in this folder shows up in DeskLink under **Plugins → Browse Plugins**, where you pick what to
install. `scripts/build-app.sh` bundles the folder into the app (`Contents/Resources/plugins`), so rebuild after
adding or changing one. Nothing here is installed automatically.

| File | Runs on | What it does |
|---|---|---|
| `desktop-health.sh` | a desktop | Uptime, load, memory, home disk; top processes, big folders |

## Using plugins

See [Using plugins](../README.md#using-plugins) in the main README for the card, favourites and choosing a desktop.

## Installing

- **In the app:** Plugins page → **Browse Plugins** → **Install**. The plugin is copied to
  `~/Library/Application Support/DeskLink/plugins/` and starred. **Update…** shows when your copy differs from
  the one here (a newer version, or your own edits) and asks before replacing it.
- **By hand:** copy a file into `~/Library/Application Support/DeskLink/plugins/`. DeskLink picks it up on its own.

## Adding a plugin to the catalog

Contributions are welcome. Plugins here should be useful to anyone: no company-specific tools, hostnames or
credentials.

1. Write it as described in the main README's [Writing a plugin](../README.md#writing-a-plugin) section
   (`# @name`, `# @icon`, `# @about`, `# @target`, `# @refresh`, `# @button` headers, then the body).
2. Save it here with a `.sh`, `.zsh` or `.bash` extension. The file name is the plugin's identity: an installed
   copy with the same name is what **Update…** compares against, so don't rename a published plugin.
3. Test it in place without rebuilding: start DeskLink with the catalog pointed at this folder,
   `DESKLINK_PLUGIN_CATALOG="$PWD/plugins" build/DeskLink.app/Contents/MacOS/DeskLink`.
4. Rebuild with `scripts/build-app.sh` so the app carries it.

Keep display scripts fast and read-only, put changes behind buttons, and destructive ones behind `confirm`.
Plugins run as the user with their credentials; only add scripts you'd be happy for anyone to install.
