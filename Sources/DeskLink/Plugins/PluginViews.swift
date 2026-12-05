import DeskLinkCore
import SwiftUI

struct PluginsPage: View {
    @Environment(AppModel.self) private var app
    @State private var showNew = false
    @State private var showHelp = false
    @State private var showCatalog = false

    var body: some View {
        let store = app.plugins!
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Plugins").font(.largeTitle.weight(.bold))
                        Text("Small scripts with a display and buttons. ★ pins one to the sidebar and menu bar.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { showCatalog = true } label: { Label("Browse Plugins", systemImage: "square.grid.2x2") }
                        .controlSize(.large)
                    Button { showNew = true } label: { Label("New Plugin", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .keyboardShortcut("n", modifiers: .command)
                    Menu {
                        Button("Refresh All") { store.refreshVisible() }
                        Button("Show Plugins Folder") { store.reveal() }
                        Divider()
                        Button("Plugin Format…") { showHelp = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .controlSize(.large)
                }
                if store.plugins.isEmpty {
                    ContentUnavailableView {
                        Label("No plugins", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("Install a ready-made one from the catalog or write your own.")
                    } actions: {
                        Button("Browse Plugins…") { showCatalog = true }.buttonStyle(.borderedProminent)
                        Button("New Plugin…") { showNew = true }
                    }
                    .padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340, maximum: 560), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 14) {
                        ForEach(store.sorted) { p in
                            PluginCard(store: store, plugin: p, compact: false)
                        }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Plugins")
        .sheet(isPresented: $showNew) { NewPluginSheet(store: store) }
        .sheet(isPresented: $showHelp) { PluginHelpSheet() }
        .sheet(isPresented: $showCatalog) { PluginCatalogSheet(store: store) }
        .onAppear {
            store.windowOpen = true
            store.reload()
            for p in store.plugins where p.manifest.display && store.state(p).lastRun == nil { store.refresh(p) }
        }
        .onDisappear { store.windowOpen = false }
    }
}

/// One plugin, large, with its script source underneath.
struct PluginDetailPage: View {
    @Environment(AppModel.self) private var app
    let plugin: Plugin
    @State private var source = ""

    var body: some View {
        let store = app.plugins!
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PluginCard(store: store, plugin: plugin, compact: false)
                HStack {
                    SectionHeader(title: "Script", subtitle: plugin.id)
                    Button { store.edit(plugin) } label: { Label("Edit", systemImage: "pencil") }
                    Button { store.reveal(plugin) } label: { Label("Show in Finder", systemImage: "folder") }
                }
                Text(source)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(plugin.manifest.name)
        .task(id: plugin) {
            source = (try? String(contentsOf: plugin.url, encoding: .utf8)) ?? ""
            if plugin.manifest.display, store.state(plugin).lastRun == nil { store.refresh(plugin) }
        }
    }
}

struct PluginCard: View {
    let store: PluginStore
    let plugin: Plugin
    let compact: Bool
    @Environment(AppModel.self) private var app
    @State private var confirming: PluginManifest.Button?
    @State private var confirmTrash = false

    var body: some View {
        let m = plugin.manifest
        let s = store.state(plugin)
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            header(m, s)
            if !compact && !m.about.isEmpty {
                Text(m.about).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if m.display || s.source != nil { display(s) }
            if !m.buttons.isEmpty { buttons(m) }
            if !compact, !m.warnings.isEmpty {
                Label(m.warnings.joined(separator: "\n"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(compact ? 9 : 14)
        .cardBackground(highlighted: !compact && (s.status ?? 0) != 0 && s.status != nil)
        .confirmationDialog("Run “\(confirming?.label ?? "")”?", isPresented: Binding(
            get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { b in
            Button("Run", role: .destructive) { store.press(b, of: plugin) }
        } message: { b in
            Text("On \(store.targetLabel(plugin)):\n\(b.command)")
        }
        .confirmationDialog("Move “\(m.name)” to the Trash?", isPresented: $confirmTrash) {
            Button("Move to Trash", role: .destructive) { store.trash(plugin) }
        }
    }

    private func header(_ m: PluginManifest, _ s: PluginRunState) -> some View {
        HStack(spacing: 8) {
            Image(systemName: m.icon).foregroundStyle(Color.accentColor).frame(width: 18)
            Text(m.name).font(compact ? .callout.weight(.semibold) : .headline).lineLimit(1)
            targetBadge(m)
            Spacer(minLength: 4)
            if s.running { ProgressView().controlSize(.small) }
            if m.display {
                Button { store.refresh(plugin) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh").disabled(s.running)
            }
            Button { store.toggleFavourite(plugin) } label: {
                Image(systemName: store.favourites.contains(plugin.id) ? "star.fill" : "star")
                    .foregroundStyle(store.favourites.contains(plugin.id) ? .yellow : .secondary)
            }
            .buttonStyle(.borderless)
            .help(store.favourites.contains(plugin.id) ? "Remove from favourites" : "Add to favourites (menu bar)")
            if !compact {
                Menu {
                    Button("Edit Script") { store.edit(plugin) }
                    Button("Show in Finder") { store.reveal(plugin) }
                    Divider()
                    Button("Move to Trash…", role: .destructive) { confirmTrash = true }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
    }

    @ViewBuilder
    private func targetBadge(_ m: PluginManifest) -> some View {
        if m.target == .mac {
            badge("Mac", icon: "laptopcomputer")
        } else if compact {
            badge(store.targetLabel(plugin), icon: "desktopcomputer")
        } else {
            Menu {
                ForEach(app.desktops) { d in
                    Button(d.label) { store.setDesktop(d.id, for: plugin) }
                }
            } label: {
                badge(store.targetLabel(plugin), icon: "desktopcomputer", chevron: true)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Which desktop this plugin runs on")
        }
    }

    private func badge(_ text: String, icon: String, chevron: Bool = false) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
            Text(text).lineLimit(1)
            if chevron { Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)) }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    private func display(_ s: PluginRunState) -> some View {
        let color: Color = switch s.status {
        case nil, 0: .clear
        case 2: .orange
        default: .red
        }
        let text = s.output.isEmpty ? (s.running ? "Running…" : "Not run yet.") : s.output
        return VStack(alignment: .leading, spacing: 3) {
            ScrollView {
                Text(compact ? Self.firstLines(text, 3) : text)
                    .font(.system(compact ? .caption : .callout, design: .monospaced))
                    .foregroundStyle(s.output.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(8)
            }
            .frame(minHeight: compact ? 0 : 44, maxHeight: compact ? 60 : 140)
            .fixedSize(horizontal: false, vertical: compact)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(color == .clear ? Color.secondary.opacity(0.2) : color, lineWidth: color == .clear ? 0.5 : 1.5))
            if !compact, let last = s.lastRun {
                Text((s.source.map { "\($0) · " } ?? "") + "updated \(last.formatted(.relative(presentation: .named)))"
                     + (s.status.map { $0 == 0 ? "" : " · exit \($0)" } ?? ""))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func buttons(_ m: PluginManifest) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 90 : 120), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(m.buttons) { b in
                Button {
                    if b.confirm { confirming = b } else { store.press(b, of: plugin) }
                } label: {
                    HStack(spacing: 4) {
                        if b.terminal { Image(systemName: "terminal").font(.caption2) }
                        Text(b.label).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .controlSize(compact ? .small : .regular)
                .help(b.terminal ? "Opens in Terminal: \(b.command)" : b.command)
                .disabled(store.state(plugin).running && !b.terminal)
            }
        }
    }

    static func firstLines(_ s: String, _ n: Int) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false).prefix(n).joined(separator: "\n")
    }
}

struct PluginCatalogSheet: View {
    let store: PluginStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReplace: CatalogPlugin?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Plugins").font(.title2.weight(.semibold))
                Text("Install copies a plugin into your plugins folder and stars it. After that it's your file: edit it freely.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(20)
            Divider()
            if store.catalog.isEmpty {
                ContentUnavailableView("No plugins in the catalog", systemImage: "square.grid.2x2",
                                       description: Text("The app bundle has no plugins folder. Rebuild with scripts/build-app.sh."))
                    .frame(maxHeight: .infinity)
            } else {
                List(store.catalog) { c in row(c) }
                    .listStyle(.inset)
            }
            Divider()
            HStack {
                if let dir = PluginCatalog.directory {
                    Button("Show Catalog Folder") { NSWorkspace.shared.open(dir) }
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 600, height: 480)
        .onAppear { store.reloadCatalog(); store.reload() }
        .alert("Replace your copy of \(confirmReplace?.manifest.name ?? "")?",
               isPresented: Binding(get: { confirmReplace != nil }, set: { if !$0 { confirmReplace = nil } })) {
            Button("Replace", role: .destructive) { if let c = confirmReplace { store.install(c) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your installed \(confirmReplace?.id ?? "") is different from the catalog's (an update, or your own edits). Replacing it loses any edits.")
        }
    }

    private func row(_ c: CatalogPlugin) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: c.manifest.icon).font(.title2).frame(width: 30).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(c.manifest.name).font(.headline)
                    Text(c.manifest.target == .mac ? "Mac" : "Desktop")
                        .font(.caption2.weight(.medium)).padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                if !c.manifest.about.isEmpty {
                    Text(c.manifest.about).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !c.manifest.buttons.isEmpty {
                    Text("Buttons: " + c.manifest.buttons.map(\.label).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            switch store.status(c) {
            case .notInstalled:
                Button("Install") { store.install(c) }.buttonStyle(.borderedProminent)
            case .installed:
                Label("Installed", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
            case .differs:
                Button("Update…") { confirmReplace = c }
                    .help("Your copy differs from the catalog's")
            }
        }
        .padding(.vertical, 6)
    }
}

struct NewPluginSheet: View {
    let store: PluginStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var target: PluginManifest.Target = .mac

    var body: some View {
        Form {
            TextField("Name", text: $name, prompt: Text("My plugin"))
            Picker("Runs on", selection: $target) {
                Text("This Mac").tag(PluginManifest.Target.mac)
                Text("A desktop").tag(PluginManifest.Target.desktop)
            }
            .pickerStyle(.radioGroup)
            Text("Creates a starter script in the plugins folder and opens it in your text editor. Save it and the card updates.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    if let p = store.newPlugin(name: name.trimmingCharacters(in: .whitespaces), target: target) {
                        store.edit(p)
                    }
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

struct PluginHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Plugin format").font(.title2.weight(.semibold))
            Text("A plugin is a bash or zsh script in the plugins folder with header lines:")
            Text(#"""
            #!/bin/zsh
            # @name     Mac disk
            # @icon     internaldrive          SF Symbol name
            # @about    One-line description
            # @target   mac                    mac | desktop
            # @refresh  120                    seconds, 0 = manual
            # @display  yes                    no = buttons only
            # @button   Open top | terminal | top
            # @button   Clean up | run,confirm | rm -rf ~/tmp/cache

            ...script body: its output fills the display...
            """#)
            .font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            VStack(alignment: .leading, spacing: 4) {
                Text("• **run** buttons show their output in the display; **terminal** buttons open Terminal for interactive commands; add **confirm** to ask first, or **mac** to run a desktop plugin's button on this Mac.")
                Text("• Exit status 0 is normal, 2 shows amber, anything else red.")
                Text("• Desktop plugins run on the desktop picked on the card, over the existing SSH connection.")
                Text("• Environment: DESKLINK_PLUGIN, DESKLINK_TARGET, DESKLINK_HOST, DESKLINK_LABEL.")
                Text("• Starred plugins appear in the menu bar and keep refreshing in the background.")
            }
            .font(.callout)
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 560)
    }
}

/// Favourites strip at the top of the menu bar window.
struct FavouritePluginsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let store = app.plugins!
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Favourites").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("All Plugins") {
                    app.sidebar = .plugins
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.link).font(.caption)
            }
            if store.favouritePlugins.isEmpty {
                Text("Star a plugin to pin it here.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.favouritePlugins) { p in
                PluginCard(store: store, plugin: p, compact: true)
            }
        }
    }
}
