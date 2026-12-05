import DeskLinkCore
import SwiftUI

struct ProjectSidebarRow: View {
    @Environment(AppModel.self) private var model
    let project: Project

    var body: some View {
        let running = project.terminals.filter { if case .running = model.status($0) { return true }; return false }.count
        let ended = project.terminals.filter { if case .ended = model.status($0) { return true }; return false }.count
        VStack(alignment: .leading, spacing: 1) {
            Label(project.name, systemImage: "folder").lineLimit(1)
            Text(project.terminals.isEmpty ? "No terminals"
                 : "\(project.terminals.count) terminal\(project.terminals.count == 1 ? "" : "s") · \(running) running"
                   + (ended > 0 ? " · \(ended) ended" : ""))
                .font(.caption).foregroundStyle(ended > 0 ? Color.orange : Color.secondary).lineLimit(1)
                .padding(.leading, 26)
        }
    }
}

struct ProjectPage: View {
    @Environment(AppModel.self) private var model
    let projectID: UUID
    @State private var showAdd = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var previews: [UUID: String] = [:]

    var body: some View {
        if let project = model.project(projectID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header(project)
                    if project.terminals.isEmpty {
                        ContentUnavailableView {
                            Label("No terminals yet", systemImage: "terminal")
                        } description: {
                            Text("Add terminals on any of your desktops. Each one is a screen session: close its window, disconnect or quit DeskLink, and it keeps running. Open it again and it's exactly where you left it.")
                        } actions: {
                            Button("Add Terminal…") { showAdd = true }.buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 30)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 360, maximum: 640), spacing: 14, alignment: .top)],
                                  alignment: .leading, spacing: 14) {
                            ForEach(project.terminals) { t in
                                TerminalCard(project: project, terminal: t, preview: previews[t.id])
                            }
                        }
                    }
                }
                .padding(24)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle(project.name)
            .sheet(isPresented: $showAdd) { AddTerminalSheet(projectID: projectID) }
            .alert("Rename project", isPresented: $renaming) {
                TextField("Name", text: $newName)
                Button("Rename") { model.renameProject(projectID, to: newName) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete \(project.name)?", isPresented: $confirmDelete) {
                Button("Delete, keep sessions running") { Task { await model.deleteProject(projectID, endSessions: false) } }
                Button("Delete and end its sessions", role: .destructive) { Task { await model.deleteProject(projectID, endSessions: true) } }
            } message: {
                Text("Keeping the sessions leaves them running on the desktops (you'll still find them in each desktop's Sessions tab). Ending them stops everything running in them.")
            }
            .task(id: projectID) {
                // Keep statuses and the last few lines of each terminal fresh while the page is showing.
                while !Task.isCancelled {
                    guard let p = model.project(projectID) else { return }
                    for id in Set(p.terminals.map(\.desktopID)) {
                        if let c = model.controller(id), c.state.isConnected { await c.refreshSessions() }
                    }
                    for t in p.terminals {
                        guard let c = model.controller(t.desktopID), c.state.isConnected else { continue }
                        switch model.status(t) {
                        case .running, .ended: previews[t.id] = await c.capture(t.sessionName, lines: 8)
                        default: previews[t.id] = nil
                        }
                    }
                    try? await Task.sleep(for: .seconds(8))
                }
            }
        } else {
            ContentUnavailableView("Project not found", systemImage: "folder")
        }
    }

    private func header(_ project: Project) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.largeTitle.weight(.bold))
                Text("Terminals stay running on the desktops. Each opens in its own Terminal window, right where you left it.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { showAdd = true } label: { Label("Add Terminal", systemImage: "plus") }
                .controlSize(.large)
            Button { model.openAll(project) } label: { Label("Open All", systemImage: "macwindow.on.rectangle") }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(project.terminals.isEmpty)
                .help("Opens every terminal in its own Terminal window")
            Menu {
                Button("Rename…") { newName = project.name; renaming = true }
                Divider()
                Button("Delete Project…", role: .destructive) { confirmDelete = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().controlSize(.large)
        }
    }
}

struct TerminalCard: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let terminal: ProjectTerminal
    let preview: String?
    @State private var confirmRemove = false
    @State private var renaming = false
    @State private var renamingSession = false
    @State private var newName = ""

    var body: some View {
        let status = model.status(terminal)
        let desktop = model.desktop(terminal.desktopID)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon(status)).foregroundStyle(tint(status)).frame(width: 18)
                Text(terminal.name).font(.headline).lineLimit(1)
                statusBadge(status)
                Spacer()
                Menu {
                    Button("Rename…") { newName = terminal.name; renaming = true }
                    Button("Rename Session…") { renamingSession = true }
                        .disabled(model.controller(terminal.desktopID)?.sessions.contains { $0.name == terminal.sessionName } != true)
                    Divider()
                    Button("Remove from Project…", role: .destructive) { confirmRemove = true }
                } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            HStack(spacing: 6) {
                Chip(text: desktop?.label ?? "removed desktop", icon: "desktopcomputer")
                Chip(text: terminal.directory, icon: "folder")
            }
            Text(previewText(status))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color(nsColor: .init(white: 0.9, alpha: 1)))
                .lineLimit(8, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .init(white: 0.12, alpha: 1))))
            HStack {
                Text("screen: \(terminal.sessionName)").font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1)
                Spacer()
                Button { model.open(terminal, in: project) } label: {
                    Label(openLabel(status), systemImage: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(.borderedProminent)
                .disabled(status == .offline || desktop == nil)
                .help(openHelp(status))
            }
        }
        .padding(14)
        .cardBackground()
        .sheet(isPresented: $renamingSession) {
            if let d = desktop, let c = model.controller(d.id) {
                RenameSessionSheet(desktop: d, controller: c, current: terminal.sessionName)
            }
        }
        .alert("Rename terminal", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { model.updateTerminal(project.id, terminal.id) { $0.name = n } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Only the name shown on this card changes. To rename the screen session itself, use Rename Session….") }
        .confirmationDialog("Remove \(terminal.name)?", isPresented: $confirmRemove) {
            Button("Remove, keep session running") { Task { await model.removeTerminal(project.id, terminal.id, endSession: false) } }
            Button("Remove and end the session", role: .destructive) { Task { await model.removeTerminal(project.id, terminal.id, endSession: true) } }
        } message: {
            Text("Ending the session stops everything running in it on \(desktop?.label ?? "the desktop").")
        }
    }

    private func previewText(_ s: TerminalStatus) -> String {
        switch s {
        case .offline: return "\(model.desktop(terminal.desktopID)?.label ?? "Desktop") isn't connected."
        case .notStarted: return "Not running. Opening it starts a shell in \(terminal.directory)."
        case .unknown: return model.controller(terminal.desktopID)?.screenError ?? "…"
        case .running, .ended:
            let p = (preview ?? "").trimmingCharacters(in: .newlines)
            return p.isEmpty ? " " : p
        }
    }

    private func openLabel(_ s: TerminalStatus) -> String {
        if case .ended = s { return "Restore…" }
        if case .notStarted = s { return "Start" }
        return "Open"
    }

    private func openHelp(_ s: TerminalStatus) -> String {
        switch s {
        case .ended(_, let claude):
            return "Shows the saved output, then lets you start a new shell there" + (claude ? " or resume Claude" : "")
        case .notStarted: return "Starts a shell in \(terminal.directory) and opens it"
        default: return "Opens it in a new Terminal window, exactly where it is (detaching any other window showing it)"
        }
    }

    @ViewBuilder
    private func statusBadge(_ s: TerminalStatus) -> some View {
        switch s {
        case let .running(attached, claude):
            Badge(text: attached ? "open" : "running", tint: .green)
            if claude { Badge(text: "Claude", icon: "sparkles", tint: .purple) }
        case let .ended(saved, claude):
            Badge(text: saved.map { "ended · saved \($0.formatted(.relative(presentation: .named)))" } ?? "ended", tint: .orange)
            if claude { Badge(text: "Claude", icon: "sparkles", tint: .purple) }
        case .notStarted: Badge(text: "not running")
        case .offline: Badge(text: "offline", tint: .secondary)
        case .unknown: EmptyView()
        }
    }

    private func icon(_ s: TerminalStatus) -> String {
        switch s {
        case .running: return "terminal.fill"
        case .ended: return "moon.zzz"
        default: return "terminal"
        }
    }

    private func tint(_ s: TerminalStatus) -> Color {
        switch s {
        case .running: return .green
        case .ended: return .orange
        default: return .secondary
        }
    }
}

struct AddTerminalSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let projectID: UUID
    @State private var desktopID: UUID?
    @State private var mode = 0          // 0 = new, 1 = existing session
    @State private var name = ""
    @State private var directory = "~"
    @State private var command = ""
    @State private var existing: String?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        let c = desktopID.flatMap { model.controller($0) }
        let inProject = Set(model.project(projectID)?.terminals.filter { $0.desktopID == desktopID }.map(\.sessionName) ?? [])
        let adoptable = (c?.sessions ?? []).filter { !inProject.contains($0.name) }
        Form {
            Picker("Desktop", selection: $desktopID) {
                ForEach(model.desktops) { d in
                    Text(d.label + (model.controller(d.id)?.state.isConnected == true ? "" : " (not connected)")).tag(Optional(d.id))
                }
            }
            Picker("Terminal", selection: $mode) {
                Text("New session").tag(0)
                Text("Existing session").tag(1)
            }
            .pickerStyle(.segmented)
            if mode == 0 {
                TextField("Name", text: $name, prompt: Text("server"))
                TextField("Folder", text: $directory, prompt: Text("~/src/myapp"))
                    .font(.body.monospaced())
                TextField("Start with (optional)", text: $command, prompt: Text("claude"), axis: .vertical)
                    .lineLimit(1...4).font(.body.monospaced())
                Text("The command is typed into the new shell once, when the terminal is created. It's never re-run automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if adoptable.isEmpty {
                    Text(c?.state.isConnected == true ? "No other sessions on this desktop." : "Connect to the desktop to see its sessions.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Session", selection: $existing) {
                        Text("Choose…").tag(String?.none)
                        ForEach(adoptable) { s in
                            Text(s.name + (s.running ? "" : " (ended)") + (s.claude ? " · Claude" : "")).tag(Optional(s.name))
                        }
                    }
                    TextField("Name", text: $name, prompt: Text(existing ?? "name"))
                }
            }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .onAppear { desktopID = desktopID ?? model.desktops.first { model.controller($0.id)?.state.isConnected == true }?.id ?? model.desktops.first?.id }
        .task(id: desktopID) { if let c, c.state.isConnected { await c.refreshSessions() } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(mode == 0 ? "Create" : "Add") {
                    guard let d = desktopID else { return }
                    working = true
                    Task {
                        let dir = mode == 1 ? (adoptable.first { $0.name == existing }?.directory ?? "~") : directory
                        error = await model.addTerminal(to: projectID, name: name.isEmpty ? (existing ?? "") : name,
                                                        desktopID: d, directory: dir,
                                                        command: mode == 0 ? command : nil,
                                                        existingSession: mode == 1 ? existing : nil)
                        working = false
                        if error == nil { dismiss() }
                    }
                }
                .disabled(working || desktopID == nil || (mode == 0 && c?.state.isConnected != true) || (mode == 1 && existing == nil))
            }
        }
    }
}

struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        Form {
            TextField("Name", text: $name, prompt: Text("Payments API"))
            Text("A project groups terminals on one or more desktops so you can open them all at once.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") { model.addProject(name: name); dismiss() }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}
