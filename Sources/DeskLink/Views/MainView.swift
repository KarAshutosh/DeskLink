import DeskLinkCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var showAdd = false
    @State private var showNewProject = false
    @State private var confirmRemove: Desktop?

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.sidebar) {
                Label("Overview", systemImage: "square.grid.2x2").tag(SidebarItem.overview)

                Section("Desktops") {
                    ForEach(model.desktops) { d in
                        DesktopSidebarRow(desktop: d)
                            .tag(SidebarItem.desktop(d.id))
                            .contextMenu { desktopMenu(d) }
                    }
                }

                Section("Projects") {
                    ForEach(model.projects) { p in
                        ProjectSidebarRow(project: p).tag(SidebarItem.project(p.id))
                            .contextMenu {
                                Button("Open All Terminals") { model.openAll(p) }.disabled(p.terminals.isEmpty)
                            }
                    }
                    Button { showNewProject = true } label: { Label("New Project", systemImage: "plus") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }

                Section("Plugins") {
                    Label("All Plugins", systemImage: "puzzlepiece.extension").tag(SidebarItem.plugins)
                    ForEach(model.plugins.favouritePlugins) { p in
                        PluginSidebarRow(plugin: p).tag(SidebarItem.plugin(p.id))
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button { showAdd = true } label: { Label("Add Desktop", systemImage: "plus") }
                        .buttonStyle(.borderless)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItemGroup {
                Button { openWindow(id: "files") } label: { Label("Files", systemImage: "folder") }
                    .help("Open the Files window (⇧⌘F)").keyboardShortcut("f", modifiers: [.command, .shift])
                Button { model.sidebar = .plugins } label: { Label("Plugins", systemImage: "puzzlepiece.extension") }
                    .help("Plugins (⇧⌘P)").keyboardShortcut("p", modifiers: [.command, .shift])
                Button { model.sidebar = .overview } label: { Label("Overview", systemImage: "square.grid.2x2") }
                    .help("Overview (⌘0)").keyboardShortcut("0", modifiers: .command)
            }
        }
        .sheet(isPresented: $showAdd) { AddDesktopSheet() }
        .sheet(isPresented: $showNewProject) { NewProjectSheet() }
        .confirmationDialog("Remove \(confirmRemove?.label ?? "")?", isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }
        ), presenting: confirmRemove) { d in
            Button("Remove", role: .destructive) { Task { await model.removeDesktop(d.id) } }
        } message: { _ in
            Text("Its port forwards are turned off and its folder is unmounted. Nothing on the desktop itself is changed, and its screen sessions keep running.")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.sidebar {
        case let .desktop(id):
            if let d = model.desktop(id), let c = model.controller(id) {
                DesktopDetailView(desktop: d, controller: c, onRemove: { confirmRemove = d }).id(id)
            } else {
                OverviewPage(onAdd: { showAdd = true })
            }
        case let .project(id):
            ProjectPage(projectID: id).id(id)
        case .plugins:
            PluginsPage()
        case let .plugin(pid):
            if let p = model.plugins.plugins.first(where: { $0.id == pid }) {
                PluginDetailPage(plugin: p).id(pid)
            } else {
                PluginsPage()
            }
        case .overview, nil:
            OverviewPage(onAdd: { showAdd = true })
        }
    }

    @ViewBuilder
    private func desktopMenu(_ d: Desktop) -> some View {
        if let c = model.controller(d.id) {
            Button("Open Shell in Terminal") { c.openShell() }
            BrowseFilesButton(location: .desktop(d.id), label: "Browse Files")
            Divider()
            if c.state == .idle || c.state.isAuthOrError {
                Button("Connect") { c.connect() }
            } else {
                Button("Disconnect") { c.disconnect() }
            }
            Divider()
            Button("Remove…", role: .destructive) { confirmRemove = d }
        }
    }
}

struct DesktopSidebarRow: View {
    @Environment(AppModel.self) private var model
    let desktop: Desktop

    var body: some View {
        HStack(spacing: 8) {
            if let c = model.controller(desktop.id) { StatusDot(state: c.state) }
            VStack(alignment: .leading, spacing: 1) {
                Text(desktop.label).lineLimit(1)
                Text(model.summary(desktop))
                    .font(.caption)
                    .foregroundStyle(model.controller(desktop.id)?.state.isAuthOrError == true ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }
}

struct PluginSidebarRow: View {
    @Environment(AppModel.self) private var model
    let plugin: Plugin

    var body: some View {
        let s = model.plugins.state(plugin)
        HStack(spacing: 8) {
            Image(systemName: plugin.manifest.icon).frame(width: 16).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(plugin.manifest.name).lineLimit(1)
                if plugin.manifest.display, let line = s.output.split(separator: "\n").first {
                    Text(line).font(.caption).lineLimit(1)
                        .foregroundStyle(s.status == 2 ? Color.orange : (s.status ?? 0) != 0 ? Color.red : Color.secondary)
                }
            }
        }
    }
}

// MARK: Overview

struct OverviewPage: View {
    @Environment(AppModel.self) private var model
    var onAdd: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                stats
                SectionHeader(title: "Desktops", subtitle: "\(model.connectedCount) of \(model.desktops.count) connected")
                if model.desktops.isEmpty {
                    ContentUnavailableView {
                        Label("No desktops", systemImage: "desktopcomputer")
                    } description: {
                        Text("Add the Linux machines you SSH into to manage sessions, ports and files.")
                    } actions: {
                        Button("Add Desktop", action: onAdd).buttonStyle(.borderedProminent)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(model.desktops) { d in DesktopCard(desktop: d) }
                    }
                }
                let favs = model.plugins.favouritePlugins
                if !favs.isEmpty {
                    HStack {
                        SectionHeader(title: "Favourite Plugins")
                        Button("All Plugins") { model.sidebar = .plugins }.buttonStyle(.link)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(favs) { p in PluginCard(store: model.plugins, plugin: p, compact: false) }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1200, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Overview")
        .task {
            // Keep session counts on the cards fresh while the overview is showing.
            while !Task.isCancelled {
                for c in model.controllers.values where c.state.isConnected { await c.refreshSessions() }
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Overview").font(.largeTitle.weight(.bold))
                Text(Date.now.formatted(date: .complete, time: .omitted)).foregroundStyle(.secondary)
            }
            Spacer()
            if model.controllers.values.contains(where: { $0.state == .idle || $0.state.isAuthOrError }) {
                Button { model.connectAll() } label: { Label("Connect All", systemImage: "bolt.horizontal") }
                    .controlSize(.large)
            }
            BrowseFilesButton(location: .mac, label: "Open Files")
                .controlSize(.large)
        }
    }

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 14) {
            StatTile(icon: "desktopcomputer", value: "\(model.connectedCount)/\(model.desktops.count)",
                     label: "desktops connected",
                     tint: model.connectedCount == model.desktops.count ? .green : .orange)
            StatTile(icon: "terminal", value: "\(model.sessionCount)", label: "screen sessions running", tint: .blue)
            StatTile(icon: "arrow.left.arrow.right", value: "\(model.activeForwardCount)/\(model.totalForwardCount)",
                     label: "port forwards active",
                     tint: model.activeForwardCount == model.totalForwardCount ? .purple : .orange)
        }
    }
}

struct DesktopCard: View {
    @Environment(AppModel.self) private var model
    let desktop: Desktop

    var body: some View {
        if let c = model.controller(desktop.id) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    StatusDot(state: c.state, size: 10)
                    Text(desktop.label).font(.headline).lineLimit(1)
                    Spacer()
                }
                problem(c)

                HStack(spacing: 18) {
                    metric("terminal", "\(c.runningSessions.count)", c.runningSessions.count == 1 ? "session" : "sessions")
                    metric("arrow.left.arrow.right", "\(c.activeForwards.count)/\(desktop.forwards.count)", "ports")
                    metric(c.mounted ? "externaldrive.fill" : "externaldrive", c.mounted ? "On" : "Off", "mount")
                }

                if !c.runningSessions.isEmpty || !desktop.forwards.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(c.runningSessions.prefix(4)) { s in Chip(text: s.name, icon: "terminal") }
                        if c.runningSessions.count > 4 { Chip(text: "+\(c.runningSessions.count - 4)") }
                        ForEach(desktop.forwards.filter(\.enabled)) { f in
                            Chip(text: f.direction == .desktopToMac ? ":\(f.desktopPort)→Mac" : "Mac:\(f.macPort)→",
                                 icon: f.direction == .desktopToMac ? "arrow.down.left" : "arrow.up.right",
                                 active: c.activeForwards.contains(f.id))
                        }
                    }
                }

                Divider()
                HStack(spacing: 8) {
                    Button { c.openShell() } label: { Label("Terminal", systemImage: "terminal") }
                        .help("Open a shell in Terminal")
                    BrowseFilesButton(location: .desktop(desktop.id))
                    Spacer()
                    if c.state == .idle || c.state.isAuthOrError {
                        Button("Connect") { c.connect() }.buttonStyle(.borderedProminent)
                    }
                    Button { model.sidebar = .desktop(desktop.id) } label: { Image(systemName: "chevron.right") }
                        .help("Details")
                }
                .controlSize(.small)
            }
            .padding(14)
            .cardBackground()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.sidebar = .desktop(desktop.id) }
        }
    }

    @ViewBuilder
    private func problem(_ c: DesktopController) -> some View {
        switch c.state {
        case .authError:
            HStack {
                Label("SSH login failed", systemImage: "key.slash").foregroundStyle(.red)
                Spacer()
                Button("Log In…") { QuickActions.tryLogin(host: desktop.host) }.controlSize(.small)
            }
            .font(.caption)
        case let .error(msg):
            Label(msg, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red).lineLimit(2)
        case let .retrying(reason, _):
            Label(reason, systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.orange).lineLimit(2)
        case .connecting:
            Label("Connecting…", systemImage: "ellipsis").font(.caption).foregroundStyle(.secondary)
        case .idle:
            Text("Not connected").font(.caption).foregroundStyle(.secondary)
        case .connected:
            Text(desktop.host).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    private func metric(_ icon: String, _ value: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.callout.weight(.semibold).monospacedDigit())
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: Add desktop

struct AddDesktopSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var label = ""
    @State private var labelEdited = false

    var body: some View {
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        let error = trimmedHost.isEmpty ? nil : model.validateNewDesktop(host: trimmedHost, label: label)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer.and.arrow.down").font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Add Desktop").font(.title2.weight(.semibold))
                    Text("Any Linux machine you can `ssh` into from this Mac.").foregroundStyle(.secondary)
                }
            }
            .padding([.horizontal, .top], 20)
            Form {
                TextField("Hostname", text: $host, prompt: Text("devbox.example.com"))
                    .onChange(of: host) { _, new in
                        if !labelEdited { label = defaultLabel(forHost: new.trimmingCharacters(in: .whitespaces)) }
                    }
                TextField("Label", text: $label)
                    .onChange(of: label) { _, new in
                        if new != defaultLabel(forHost: trimmedHost) { labelEdited = true }
                    }
                if let error { Label(error, systemImage: "xmark.octagon").foregroundStyle(.red).font(.callout) }
                Text("A hostname or a Host alias from ~/.ssh/config. DeskLink logs in with `ssh` without prompting, so use a key (in ssh-agent or the Keychain) rather than a password.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            .formStyle(.grouped)
        }
        .frame(width: 540)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    model.addDesktop(host: trimmedHost, label: label)
                    dismiss()
                }
                .disabled(trimmedHost.isEmpty || error != nil)
            }
        }
    }
}
