# DeskLink

A macOS app (main window, Files window, and menu bar) for working across several remote Linux machines ("desktops") over SSH: persistent terminal sessions, port forwards, file transfers and Finder mounts in one place.

DeskLink is free and open source under the [MIT License](LICENSE).

The main window has a sidebar with **Overview**, your **Desktops**, **Projects** and **Plugins**:

- **Overview** (⌘0): tiles for connected desktops, running screen sessions and active port forwards, plus a card per desktop showing its sessions, forwards and mount, with Terminal and Files buttons. Problems such as a failed SSH login or reconnecting are shown on the card with a fix button (Log In…, Retry).
- **A desktop**: its status, Terminal / Files / Connect buttons, and three sections: **Sessions**, **Ports** and **Mount**.
- **A project**: a group of terminals on one or more desktops that you open together. See [Projects](#projects).
- **Plugins** (⇧⌘P): all plugins; starred ones are also listed in the sidebar with their latest status line.

Shells and sessions always open in the real **Terminal** app. Files live in their own **Files** window (or, optionally, the real Finder via a mount). Neither is mixed into the main window.

The menu bar panel shows a one-line summary, ★ favourite plugins, and each desktop with quick buttons (Terminal, Files, connect) and switches for its port forwards.

Features:

- **Sessions**: shells and commands in GNU screen on a desktop. They keep running when you disconnect. You can preview their output live and attach in Terminal to the exact same view. Every **Terminal** button (desktop page, Overview card, menu bar, right-click a desktop) opens a new screen session, `shell-1`, `shell-2`, …, so closing the window doesn't lose it; reattach or kill it from the Sessions tab. Your own `ssh <desktop>` logins are left as they are. **Rename** any session (right-click it, the pencil next to its name, or double-click the name): it renames the screen session on the desktop itself, so `screen -ls` shows it too, keeps running and stays attached, takes its saved output along, and project terminals using it follow. Names are letters, digits, `-` and `_`; anything else you type becomes `-` ("My API server" → `My-API-server`). Terminal window titles show `<session> - <desktop>` and update live on rename.
- **Projects**: named sets of terminals across desktops, each opening in its own Terminal window exactly where you left it. See below.
- **Ports**: switch `ssh -L` (desktop → Mac) and `ssh -R` (Mac → desktop) forwards on and off. **Add Forward** takes one port or several at once: a list or ranges such as `3000, 5173, 8080-8085` (up to 64 per add). With several, each Mac port matches its desktop port; a preview shows every forward and skips any that can't be added (Mac ports below 1024, ports already in use) with the reason. **Detect** lists ports listening on the desktop.
- **File browser** (⇧⌘F, or **Files** in the toolbar, menu bar or any desktop card): Finder-style tabs over your Mac and every desktop. See below.
- **Finder mounts** (optional): mount a desktop's home folder in Finder at `~/DeskLink/<label>` (needs sshfs).
- **Plugins** (⇧⌘P): small bash/zsh scripts with a display area and buttons. Starred ones sit at the top of the menu bar. See below.
- **Desktops**: add and remove them with + / − (right-click a desktop to remove it).

## File browser

- **Tabs** (⌘T, the + button, right-click a desktop in the sidebar → Open in New Tab) and **side-by-side panes** (⌥⌘S). Each tab can be on the Mac or any desktop. Tabs are restored on relaunch.
- **Drag and drop like Finder**:
  - Between tabs and panes, including desktop ↔ desktop. Hover a drag over a tab to switch to it, or drop on the tab, a breadcrumb, or a sidebar entry.
  - From Finder into any tab uploads. Dragging desktop files out to Finder or the Desktop downloads them.
  - Dropping onto a folder row puts the items inside that folder.
  - Within the same location a drag moves; across locations it copies. Hold ⌥ to copy instead of move.
- **Keys**: double-click or ⌘↓ opens, ⌘↑ goes to the enclosing folder, Return renames, ⌘⌫ deletes, ⇧⌘N makes a new folder, ⇧⌘G goes to a path, ⇧⌘. shows hidden files, ⌘R refreshes, ⌘[ / ⌘] go back/forward. Type to jump to a name. Columns are sortable.
- **Delete**: Mac items go to the Trash. Desktop items are deleted permanently after you confirm. The app refuses to delete `/`, top-level folders, or home folders.
- **Name clashes** ask whether to Replace or Skip.
- **Transfers** stream as tar over the existing SSH connection (nothing staged on the Mac for desktop ↔ desktop). They show progress and can be cancelled in the Transfers popover. Mac metadata (`._` files, xattrs) is not sent to Linux.
- Opening a desktop file downloads a copy to `~/Library/Caches/DeskLink/Open/` and opens that. Edits are **not** synced back; drag the file back to upload it.

## Projects

A project is a named set of terminals: the things you're working on, on one or more desktops. Each terminal is a [GNU screen](https://www.gnu.org/software/screen/) session on its desktop, so it keeps running when you close its window, disconnect, put the Mac to sleep or quit DeskLink. Opening it again puts you back exactly where you were, with whatever happened in the meantime, Claude Code included.

**Using them**

- **New Project** (sidebar, under Projects) and give it a name.
- **Add Terminal**: pick a desktop, give it a name and a folder, and optionally a command to start with (e.g. `claude`). The command is typed into the new shell once, when the terminal is created, and never re-run. Or choose **Existing session** to add a screen session that's already running on that desktop.
- **Open** opens one terminal in its own Terminal window; **Open All** opens every terminal in the project, one window each. If the session is showing in another window, that window is detached (screen shows `[remote detached]`), so each terminal lives in one place.
- **Just close the window** to leave a terminal: the session detaches and keeps running. DeskLink opens its session windows with a **DeskLink** Terminal profile (a copy of your default profile that doesn't ask before closing windows running ssh or screen), so there's no "terminate running processes?" dialog. That needs Terminal scripting: macOS asks once whether DeskLink may control Terminal (again after a rebuild, since the app is ad-hoc signed). If you say no, windows open with your default profile and Terminal asks as before. Your other Terminal windows are unchanged.
- **Scroll with the mouse or trackpad** as in any Terminal window, and select text normally. DeskLink's sessions start with their own screenrc (`~/.desklink/screenrc`, which reads your `~/.screenrc` first) that stops screen using Terminal's alternate screen. On the alternate screen Terminal turns scrolling into arrow-key presses, which showed up as stray characters or shell history. When you open a terminal, its earlier output (screen's history, 100 lines by default) is printed first, dimmed, so it's already in the scrollback. Sessions started before this change keep the old behaviour until they're restarted.
- **Use Claude Code's classic renderer** inside sessions (`"tui": "default"` in the desktop's `~/.claude/settings.json`). Claude's newer fullscreen renderer draws on the alternate screen with its own scrollback and handles scrolling and selection itself through mouse events, which GNU screen 4.x can't pass through intact: you couldn't scroll back to earlier replies or select anything. The classic renderer prints the conversation into the terminal, so Terminal's scrollback and selection work. Switch with `/tui classic` or `/tui fullscreen` inside Claude.
- **The mouse stays with Terminal.** Programs can ask the terminal to report every click and pointer movement (Claude Code does, at times), and screen 4.x passes that request on with no way to turn it off. Terminal then sends a code for every movement, which appeared as text like `1;15M30;15M…`, and stops scrolling and selecting itself. DeskLink's windows attach through a small relay in `dl-screen` that passes everything through except requests to turn mouse reporting on, and its sessions set `CLAUDE_CODE_DISABLE_MOUSE=1` for Claude Code. This applies to every session, including ones already running, the next time you open them.
- Inside a terminal: **Ctrl-a d** also detaches; **Ctrl-a [** still opens screen's own scrollback (Esc to leave).
- Sessions run screen in UTF-8 mode with a 256-colour terminal type (`screen-256color`), so Claude Code's boxes, symbols and colours draw correctly. Tested with Claude Code running a 5½-minute task while the window was detached, dropped and reattached at different sizes: no corrupted characters, screen steady at about 2.5 MB and 0% CPU.
- Each card shows the terminal's status (running, open, ended, offline), whether Claude Code is running in it, and its last few lines, refreshed every few seconds while the project page is open.
- Removing a terminal or deleting a project asks whether to keep the screen sessions running (they stay in each desktop's **Sessions** tab) or end them. Ending a session also stops anything it left running in the background (Claude Code's telemetry helpers, for example, outlive their terminal otherwise).

**When a desktop reboots**

A reboot ends every process on it, so no tool can put a running program back. Here's what DeskLink does instead:

- While connected, it saves each screen session's output every minute (`~/.desklink/screens` on the desktop), along with the shell's folder and, if Claude Code is running there, its command line and conversation.
- After the reboot, the terminal shows **ended** and its **Restore…** button opens a window with the saved output and a choice:
  - **n**: a new shell in the same folder, with the old output above it.
  - **c** (when Claude was running): resume Claude in that folder with the same command and flags plus `--resume <conversation>` (the conversation it was in; `--continue` if it can't tell).
  - **q**: close.

  Nothing restarts on its own: re-running a command could repeat its side effects, so you choose.
- Tested on a real reboot of a desktop: Claude came back in the same conversation and answered a follow-up about what was asked before the reboot.
- What you lose: anything that happened after the last save (up to a minute), anything printed while DeskLink wasn't running, and the in-progress state of running programs (a Claude tool call in flight, a build).

**How it works**

Previews, project cards and saved output read the screen the way a terminal does: screen 4.x's own `hardcopy` keeps only the low byte of each character (so `─╭✔` would come out as garbage), so the helper briefly attaches a hidden display of the window's exact size, renders screen's redraw, and detaches it again with Ctrl-a d. Nothing resizes and an attached window receives nothing. Older history lines above the visible screen come from `hardcopy`, with non-ASCII shown as `·`.

DeskLink installs a small helper, `~/.desklink/bin/dl-screen` ([scripts/desktop/dl-screen](scripts/desktop/dl-screen)), on each desktop when it connects (updating it when it changes), and installs `screen` with `sudo apt-get/dnf/yum install screen` if it's missing (this needs passwordless sudo; otherwise install GNU screen yourself). The desktop's **Sessions** tab uses the same helper, so project terminals also show up there. Projects are saved with your desktops in `~/Library/Application Support/DeskLink/config.json`.

## Plugins

A plugin is a small bash or zsh script that DeskLink shows as a card: a display (whatever the script prints, refreshed on a timer) and buttons that run commands on your Mac or on a desktop. Installed plugins are ordinary files in `~/Library/Application Support/DeskLink/plugins/`; DeskLink picks up new, edited and deleted files on its own. Nothing is installed to begin with.

### Using plugins

#### Installing

Open **Plugins** in the sidebar (⇧⌘P) and click **Browse Plugins**. It lists every plugin in this repository's [`plugins/`](plugins/) folder, which `scripts/build-app.sh` bundles into the app. Each row shows what the plugin does, where it runs and its buttons.

- **Install** copies the plugin into your plugins folder and stars it. From then on it's your file: edit it or delete it as you like.
- **Installed ✓** means your copy is the same as the catalog's.
- **Update…** means your copy differs from the catalog's (a newer version shipped, or you edited yours). It asks before replacing your copy, because replacing loses your edits.

Deleted a plugin by mistake? Install it again from Browse Plugins. You can also install any plugin someone sends you by dropping the file into the plugins folder (Plugins page: **… → Show Plugins Folder**).

Available now:

| Plugin | Runs on | Display | Buttons |
|---|---|---|---|
| Desktop health | a desktop | Uptime, load, memory, home disk (amber ≥ 90%) | Top processes, Big folders in ~, Open top |

More are welcome: see [Publishing a plugin to the catalog](#publishing-a-plugin-to-the-catalog).

#### The card

- **Display**: the script's output. The card turns amber for a warning and red for an error (the script's exit status, see [Display and status](#display-and-status)). Underneath it says when it last ran.
- **↻** runs the display script now. Cards also refresh on their own every `@refresh` seconds.
- **Buttons** run their command. Buttons with a small terminal icon open Terminal instead. Buttons the plugin marks `confirm` ask first, showing the exact command and where it will run. Output from a non-Terminal button replaces the display until the next refresh.
- **Desktop badge** (desktop plugins only): the desktop the plugin runs on. Click it to pick another; DeskLink remembers your choice per plugin. Until you pick, it uses the first desktop in the sidebar. Desktop plugins only run while that desktop is connected.
- **… menu**: Edit Script (opens your text editor, never Terminal), Show in Finder, Move to Trash.

#### Favourites (★)

Click ☆ on a card to make it a favourite. Favourites appear in the sidebar under **Plugins** (with their first display line), in the menu bar menu (first 3 lines and their buttons) and refresh in the background even when the window is closed. Other plugins refresh only while the Plugins page is showing. When you come back from Terminal (e.g. after logging in with **Log In…**), plugin displays refresh and any desktop whose SSH login failed reconnects.

### Writing a plugin

**In the app:** select **Plugins** in the sidebar (⇧⌘P), click **New Plugin** (⌘N), give it a name, and choose whether it runs on this Mac or a desktop. DeskLink writes a starter script, stars it, and opens it in your text editor. Edit, save, and the card updates within a second or two.

**By hand:** create a `.sh`, `.zsh` or `.bash` file in `~/Library/Application Support/DeskLink/plugins/` (on the Plugins page: **… → Show Plugins Folder**). It doesn't need to be executable. DeskLink notices new, changed and deleted files on its own.

A plugin has three parts:

1. **A shebang** that picks the shell: `#!/bin/zsh` or `#!/bin/bash`. Without one, zsh is used.
2. **Header lines** of the form `# @key value` that describe the card. They can go anywhere, but keep them at the top.
3. **The script body.** Whatever it prints becomes the card's display.

```sh
#!/bin/zsh
# @name     Mac disk
# @icon     internaldrive
# @about    Free space on this Mac.
# @target   mac
# @refresh  600
# @button   Biggest in Downloads | run | du -sh ~/Downloads/* 2>/dev/null | sort -rh | head -10
# @button   Storage settings | run | open "x-apple.systempreferences:com.apple.settings.Storage"

df -h / | awk 'NR==2 {print $4 " free of " $2 " (" $5 " used)"; if ($5+0 >= 90) exit 2}'
```

#### Header reference

| Header | Default | Meaning |
|---|---|---|
| `@name` | file name | Card title. |
| `@icon` | `puzzlepiece.extension` | Any [SF Symbol](https://developer.apple.com/sf-symbols/) name, e.g. `key.fill`, `server.rack`, `hammer`. |
| `@about` | none | One-line description shown under the title. |
| `@target` | `mac` | `mac` runs on this Mac. `desktop` runs on one of your desktops; pick which one from the badge on the card. |
| `@refresh` | `0` | Re-run the body every N seconds. `0` means only when you click ↻. Background refresh happens for ★ favourites, or for all plugins while the Plugins page is showing, and desktop plugins only refresh while that desktop is connected. |
| `@display` | `yes` | `no` hides the display and never runs the body, for button-only plugins. |
| `@button` | none | `Label \| mode \| command`. Repeat for more buttons. Details below. |

Problems in the headers (an unknown key, a malformed button) appear as an orange warning on the card instead of failing silently.

#### Buttons

```sh
# @button   Label | mode | command
```

- **`run`**: runs `command` in the plugin's shell and on its target. The output replaces the display until the next refresh. Good for quick checks.
- **`terminal`**: opens Terminal and runs `command` there. Use it for anything interactive or long-running: `top`, `tail -f`, `ssh-add`, prompts. On a desktop it runs over SSH in that Terminal window.
- **`confirm`**: add it to either mode (`run,confirm` or `terminal,confirm`) to ask before running. The dialog shows the exact command and target. Use it for anything destructive.
- **`mac`**: add it to a desktop plugin's button (`run,mac` or `terminal,mac`) to run the command on your Mac instead of the desktop. `DESKLINK_HOST` and `DESKLINK_LABEL` still name the desktop chosen on the card, so the command can act on it from the Mac, e.g. `terminal,mac | ssh -t "$DESKLINK_HOST" htop`.

The command is everything after the second `|`, so pipes, `&&`, quotes and `$VARS` work as in a shell. Button labels must be unique within a plugin.

#### Display and status

- stdout and stderr both appear. ANSI colours are stripped, and output is capped at the last 8000 characters.
- The **exit status** colours the card: `0` normal, `2` amber (warning), anything else red (error). The Desktop health plugin uses `exit 2` when the home disk is 90% full.
- The menu bar shows the **first 3 lines**, so put the most important line first.
- Time limits: the body has 60 seconds, `run` buttons 5 minutes. Anything longer should be a `terminal` button, or should start a screen session (see below).

#### Environment

| Variable | Value |
|---|---|
| `DESKLINK_PLUGIN` | The plugin's `@name` |
| `DESKLINK_TARGET` | `mac` or `desktop` |
| `DESKLINK_HOST` | Desktop hostname (desktop plugins only) |
| `DESKLINK_LABEL` | Desktop label, e.g. `devbox-1` (desktop plugins only) |
| `DESKLINK_SCRIPTS` | The `scripts` folder bundled in DeskLink.app (`dlcp`, …) |

Mac plugins also get `/usr/local/bin` and `/opt/homebrew/bin` on `PATH`. Desktop plugins run with the desktop's normal non-interactive SSH environment (your `~/.bashrc` is read).

#### More examples

Watch a service log on a desktop:

```sh
#!/bin/bash
# @name     MyService log
# @icon     doc.text.magnifyingglass
# @target   desktop
# @refresh  30
# @button   Errors only | run | grep -i error ~/logs/my-service.log | tail -20
# @button   Follow live | terminal | tail -f ~/logs/my-service.log

tail -8 ~/logs/my-service.log
```

Start a build that keeps running after you disconnect. It starts in screen through DeskLink's helper, so it also shows up in the desktop's **Sessions** tab:

```sh
#!/bin/bash
# @name     MyPkg build
# @icon     hammer
# @target   desktop
# @display  no
# @button   Build | run | ~/.desklink/bin/dl-screen new mypkg-build ~/src/mypkg "$(printf %s 'make release' | base64 -w0)" && echo "Started screen session mypkg-build (see Sessions tab)."
# @button   Watch build | terminal | ~/.desklink/bin/dl-screen open mypkg-build
# @button   Stop build | run,confirm | ~/.desklink/bin/dl-screen kill mypkg-build
```

#### Tips

- **Test it in a terminal first**, e.g. `zsh ~/Library/Application\ Support/DeskLink/plugins/mac-disk.sh`. For a desktop plugin, run the body over `ssh <desktop>`.
- Keep the body fast and read-only. Put changes behind buttons, and destructive ones behind `confirm`.
- Star (☆) a plugin to pin it to the menu bar.
- To share a plugin, send the file, or publish it in the catalog (below).
- Plugins run as you, with your permissions and credentials. Only add scripts you've read and trust.

#### Publishing a plugin to the catalog

To make a plugin installable for everyone from **Browse Plugins**:

1. Copy it into this repository's `plugins/` folder (`.sh`, `.zsh` or `.bash`). The file name is its identity: Browse Plugins compares an installed copy with the same name, so don't rename a published plugin.
2. Try the catalog without rebuilding: `DESKLINK_PLUGIN_CATALOG="$PWD/plugins" build/DeskLink.app/Contents/MacOS/DeskLink` (quit DeskLink first).
3. Rebuild with `scripts/build-app.sh`. Users who installed an earlier version see **Update…**.

See also [`plugins/README.md`](plugins/README.md).

## Moving files between desktops

Three ways, all routed through your Mac. Desktops never connect to each other directly.

### 1. Finder volumes on the Mac

Turn on **Mount** on a desktop's page (or in the menu bar) and it appears in Finder at `~/DeskLink/<label>`, like a drive. Drag between two desktop volumes to copy (as between two USB drives). This needs FUSE-T + sshfs (`brew install macos-fuse-t/homebrew-cask/fuse-t-sshfs`).

> macOS writes `._name` files next to files that carry Mac extended attributes (downloads, Finder tags) when you copy them onto these volumes; FUSE-T has no switch for that. They're harmless but show up in `git status`. `.DS_Store` files are not written.

**Editors (VS Code and others):** an editor can open a mounted folder, but every read, search and index goes over the network, changes made on the desktop (by Claude, a build, `git pull`) don't send file-change events, and language servers and terminals run on the Mac without the desktop's tools. For real work use the editor's **Remote SSH** support instead; it runs indexing, language servers and the terminal on the desktop.

### 2. Other desktops as folders on a desktop

While DeskLink runs, every connected desktop can reach the others by its DeskLink label, the name you give it in **Add Desktop** (e.g. `devbox-2`):

```sh
cp ~/desktops/devbox-2/path/to/file .      # with rclone + FUSE: the other desktop is a folder
scp devbox-2:path/to/file .                # any desktop
ssh devbox-2                               # any desktop
```

How: the Mac forwards `127.0.0.1:<port>` to each desktop's sshd, and each desktop gets the other desktops' ports forwarded onto its own `127.0.0.1`. A managed block at the top of `~/.ssh/config` (marked `# >>> DeskLink peers`) adds the labels as host names, checking each peer's host key, taken from your Mac's `known_hosts`, under its real hostname. Logins use the desktop's own SSH key (`~/.ssh/id_ed25519`, `id_ecdsa` or `id_rsa`, the first that exists, plus its `-cert.pub` certificate if there is one); the Mac only relays the encrypted SSH stream. **Each desktop's public key must be in the other desktops' `~/.ssh/authorized_keys`.** `~/desktops/<name>` is an rclone SFTP mount; DeskLink installs rclone and FUSE with `apt-get`/`dnf`/`yum` when passwordless sudo allows it. Without them, the desktop gets the ssh/scp names only.

Turn it off with the switch under **Mount → Other desktops** on any desktop's page. Quitting DeskLink unmounts the folders; they come back when it reconnects.

### 3. `dlcp` from the Mac

```sh
scripts/dlcp devbox-1:~/notes.txt devbox-2:~/inbox/     # desktop → desktop
scripts/dlcp devbox-2:~/src/myapp ./                     # desktop → Mac (folders too)
scripts/dlcp ~/Downloads/data.csv devbox-1:~/            # Mac → desktop
scripts/dlcp --list                                      # names you can use
```

`DEST` is a folder unless there's a single file and `DEST` isn't a folder or doesn't end in `/` (then it's the new file name). Data streams through the Mac as tar; nothing is staged on disk.

### In-app Files window

Drag between panes or tabs (hover a tab to switch to it, then drop into the list). Transfers and errors are logged to `~/Library/Logs/DeskLink/transfers.log` (**Show Log** in the Transfers popover).

## From the command line (or Claude)

The app's own actions (connecting, port forwards, mounts, projects, plugin stars) are only in the app; there's no CLI or API for them, and `config.json` is rewritten by the app while it runs. These parts work from any terminal, so Claude can use them too:

| What | Where | Use |
|---|---|---|
| `dlcp` | Mac: `scripts/dlcp` | Copy Mac ↔ desktop and desktop ↔ desktop: `dlcp NAME:PATH… DEST`, `dlcp --list`. Non-interactive; reuses DeskLink's connections when it's running. |
| `dl-screen` | each desktop: `~/.desklink/bin/dl-screen` | Over ssh: `list`, `new NAME DIR [CMD_BASE64]`, `capture NAME [LINES]`, `snapshot`, `kill NAME`, `forget NAME`. `open NAME [DIR]` and `shell [DIR]` are interactive (Terminal), not for scripts. |
| Peer names | each desktop | `ssh`/`scp <label>:path` to another desktop, and `~/desktops/<label>/` folders where rclone is available (see [Moving files between desktops](#moving-files-between-desktops)). |
| Finder mounts | Mac: `~/DeskLink/<label>` | Ordinary paths while mounted. |
| Plugins | Mac: `~/Library/Application Support/DeskLink/plugins/` | Plain scripts; run them directly (desktop plugins over `ssh`). |

Example: start a build in a screen session on a desktop and read its output later.

```sh
ssh devbox.example.com \
  "~/.desklink/bin/dl-screen new build ~/src/mypkg $(printf %s 'make release' | base64)"
ssh devbox.example.com '~/.desklink/bin/dl-screen capture build 40'
```

## Build and run

```sh
./scripts/build-app.sh      # → build/DeskLink.app
open build/DeskLink.app     # optionally drag it into /Applications
./scripts/test.sh           # unit tests
```

The app icon is drawn by `scripts/make-icon.swift` (two linked desktop screens with a terminal prompt) into `Resources/AppIcon.icns`; delete that file and rebuild to regenerate it after changing the script.

This needs only the Command Line Tools, not Xcode. The scripts pin the macOS 26.5 SDK because the newer SDK's SwiftUI and swift-testing macros only ship with Xcode.

## Prerequisites

- macOS 14 or later.
- Desktops you can reach with plain `ssh <host>` from the Mac **without a prompt**: key-based login, with the key loaded in `ssh-agent` or the macOS Keychain (`UseKeychain yes` / `AddKeysToAgent yes`). DeskLink runs ssh with `BatchMode=yes`, so it can't type passwords or passphrases. Anything you need to reach them (`User`, `IdentityFile`, `ProxyJump`, `ProxyCommand`) goes in your Mac's `~/.ssh/config` as usual; you can add a desktop by its `Host` alias. If a login fails, DeskLink shows a banner; **Log In…** runs `ssh` in Terminal so you can answer any prompt, then it reconnects.
- On each desktop: Linux with bash and GNU screen (DeskLink installs screen if it can use `sudo` without a password). rclone and FUSE are optional (for `~/desktops/<name>` folders).
- Optional, for Finder mounts: FUSE-T and its sshfs build (`brew install macos-fuse-t/homebrew-cask/fuse-t-sshfs`).

## How it works

- Each desktop gets one SSH control connection (`ssh -M`, socket under `~/Library/Application Support/DeskLink/cm/`). Forwards are added and removed on it with `ssh -O forward|cancel`. Remote commands and Terminal attaches reuse it, so they're instant.
- Dropped connections reconnect with backoff (5s up to 5min) and the enabled forwards are re-applied.
- Quitting (or `killall DeskLink`) closes the connections, so all forwards turn off. **screen sessions keep running** on the desktops. A reboot ends them; DeskLink keeps their last output (see [Projects](#projects)).
- Config: `~/Library/Application Support/DeskLink/config.json`. Your Mac's `~/.ssh/config` is never modified (each desktop's `~/.ssh/config` gets a managed peers block; see [Moving files between desktops](#moving-files-between-desktops)).
- Terminal: DeskLink adds one Terminal profile, **DeskLink** (a copy of your default profile that doesn't ask before closing windows running ssh or screen), and uses it only for its session windows. Delete it in Terminal → Settings → Profiles if you stop using DeskLink.
- On each desktop: `~/.desklink/bin/dl-screen` (the screen helper), `~/.desklink/screenrc` (screen settings for DeskLink's sessions), `~/.desklink/screens/` (saved session output, mode 700), and `screen` from the distribution's packages if it was missing.

## Security

- DeskLink opens no listening sockets of its own.
- Every forward binds `127.0.0.1` explicitly on both ends (`-L 127.0.0.1:…`, `-R 127.0.0.1:…`), and GatewayPorts is never requested. Nothing is reachable from other machines.
- Commands run via argument arrays, never a local shell. Hostnames, ports, labels and session names are validated, and remote strings are single-quote escaped.
- Auth is your own SSH keys and `~/.ssh/config`. No credentials are stored.

## License

MIT. See [LICENSE](LICENSE).
