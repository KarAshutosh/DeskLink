import DeskLinkCore
import SwiftUI

struct SessionsTab: View {
    let desktop: Desktop
    let controller: DesktopController
    @State private var selected: String?
    @State private var preview = ""
    @State private var showNew = false
    @State private var confirmKill: String?
    @State private var renaming: String?
    @State private var error: String?

    var body: some View {
        Group {
            if controller.sessions.isEmpty || controller.screenReady == false {
                empty
            } else {
                HSplitView {
                    sessionList.frame(minWidth: 240, idealWidth: 280, maxWidth: 360)
                    previewPane.frame(minWidth: 380)
                }
            }
        }
        .task(id: selected) {
            preview = ""
            guard let name = selected else { return }
            while !Task.isCancelled {
                if controller.state.isConnected { preview = await controller.capture(name) }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .task(id: controller.state.isConnected) {
            while !Task.isCancelled && controller.state.isConnected {
                await controller.refreshSessions()
                if let s = selected, !controller.sessions.contains(where: { $0.name == s }) { selected = nil }
                if selected == nil { selected = controller.sessions.first?.name }
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .sheet(isPresented: $showNew) {
            NewSessionSheet(controller: controller) { name in selected = name }
        }
        .sheet(item: Binding(get: { renaming.map(RenameTarget.init) }, set: { renaming = $0?.name })) { t in
            RenameSessionSheet(desktop: desktop, controller: controller, current: t.name) { new in
                if selected == t.name { selected = new }
            }
        }
        .confirmationDialog("Kill session \(confirmKill ?? "")?", isPresented: Binding(
            get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }
        ), presenting: confirmKill) { name in
            Button("Kill", role: .destructive) {
                Task {
                    error = await controller.killSession(name)
                    if selected == name { selected = nil }
                }
            }
        } message: { _ in
            Text("Everything running in it on \(desktop.label) is stopped and its saved output is deleted.")
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(!controller.state.isConnected ? "Not connected"
                  : controller.screenReady == false ? "screen isn't available" : "No sessions running",
                  systemImage: "terminal")
        } description: {
            Text(!controller.state.isConnected
                 ? "Connect to see and start screen sessions on \(desktop.label)."
                 : controller.screenReady == false ? (controller.screenError ?? "")
                 : "Start a shell or a command in screen. It keeps running when you disconnect or close the lid, and you can reattach in Terminal to exactly where you left it.")
        } actions: {
            if controller.state.isConnected && controller.screenReady == false {
                Button("Try Again") { Task { await controller.installScreenHelper(); await controller.refreshSessions() } }
            } else if controller.state.isConnected {
                Button { showNew = true } label: { Label("New Session", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Connect") { controller.connect() }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var sessionList: some View {
        VStack(spacing: 0) {
            List(controller.sessions, selection: $selected) { s in
                HStack(spacing: 10) {
                    Image(systemName: s.running ? "terminal.fill" : "moon.zzz")
                        .foregroundStyle(!s.running ? Color.secondary : s.attached ? Color.green : Color.accentColor)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.1)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).font(.body.monospaced().weight(.medium)).lineLimit(1)
                        HStack(spacing: 4) {
                            if let d = s.date {
                                Text(s.running ? "started \(d.formatted(.relative(presentation: .named)))"
                                               : "ended · saved \(d.formatted(.relative(presentation: .named)))")
                            }
                            if s.claude { Text("· Claude") }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if s.attached { Badge(text: "attached", tint: .green) }
                    if !s.running { Badge(text: "ended", tint: .orange) }
                }
                .padding(.vertical, 3)
                .tag(s.name)
                .contextMenu {
                    Button(s.running ? "Attach in Terminal" : "Restore in Terminal…") { controller.attach(session: s.name) }
                    Button("Rename…") { renaming = s.name }
                    if s.running { Button("Kill…", role: .destructive) { confirmKill = s.name } }
                    else { Button("Forget") { Task { await controller.forgetSession(s.name) } } }
                }
            }
            Divider()
            HStack {
                Button { showNew = true } label: { Label("New Session", systemImage: "plus") }
                Spacer()
                Button { Task { await controller.refreshSessions() } } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh")
            }
            .buttonStyle(.borderless)
            .padding(8)
            if let e = error ?? controller.sessionsError {
                Text(e).font(.caption).foregroundStyle(.red).padding([.horizontal, .bottom], 8)
            }
        }
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let s = selected {
                    let running = controller.sessions.first { $0.name == s }?.running ?? true
                    Image(systemName: "terminal").foregroundStyle(.secondary)
                    Text(s).font(.headline.monospaced())
                        .onTapGesture(count: 2) { renaming = s }
                        .help("Double-click to rename")
                    Button { renaming = s } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).help("Rename this session")
                    if running { Badge(text: "live", icon: "dot.radiowaves.left.and.right", tint: .green) }
                    else { Badge(text: "ended · saved output", icon: "moon.zzz", tint: .orange) }
                    Spacer()
                    Button { controller.attach(session: s) } label: {
                        Label(running ? "Attach in Terminal" : "Restore in Terminal…", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .buttonStyle(.borderedProminent)
                    .help(running ? "Opens it in a new Terminal window, exactly where it is (detaching any other window)"
                                  : "Shows the saved output and offers a new shell there or resuming Claude")
                    if running {
                        Button(role: .destructive) { confirmKill = s } label: { Image(systemName: "xmark") }
                            .help("Kill session")
                    } else {
                        Button { Task { await controller.forgetSession(s); selected = nil } } label: { Image(systemName: "trash") }
                            .help("Forget the saved output")
                    }
                } else {
                    Text("Select a session").foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .controlSize(.small)
            .padding(10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView([.vertical, .horizontal]) {
                    Text(preview.isEmpty ? " " : preview)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color(nsColor: .init(white: 0.92, alpha: 1)))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(12)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .background(Color(nsColor: .init(white: 0.11, alpha: 1)))
                .onChange(of: preview) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }
}

struct NewSessionSheet: View {
    let controller: DesktopController
    var onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var directory = "~"
    @State private var command = ""
    @State private var attach = true
    @State private var error: String?
    @State private var working = false

    var body: some View {
        let exists = controller.sessions.contains { $0.name == name }
        let nameError: String? = name.isEmpty ? nil
            : (!Validate.sessionName(name) ? "Use letters, digits, - or _ (max 64)."
               : (exists ? "A session with that name already exists." : nil))
        Form {
            TextField("Name", text: $name, prompt: Text("build"))
            TextField("Folder", text: $directory, prompt: Text("~/src/myapp"))
                .font(.body.monospaced())
            TextField("Command (optional)", text: $command, prompt: Text("cd ~/src/myapp && make"),
                      axis: .vertical)
                .lineLimit(2...5)
                .font(.body.monospaced())
            Text("The command is typed into a shell inside screen on the desktop. It keeps running when you disconnect; when it finishes you're left at a prompt with its output. Detach with Ctrl-a d.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Open in Terminal after starting", isOn: $attach)
            if let e = nameError ?? error { Text(e).foregroundStyle(.red).font(.callout) }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Start") {
                    working = true
                    Task {
                        error = await controller.newSession(name: name, directory: directory.isEmpty ? "~" : directory, command: command)
                        working = false
                        if error == nil {
                            onCreated(name)
                            if attach { controller.attach(session: name) }
                            dismiss()
                        }
                    }
                }
                .disabled(name.isEmpty || nameError != nil || working || !controller.state.isConnected)
            }
        }
    }
}

private struct RenameTarget: Identifiable { let name: String; var id: String { name } }

/// Renames a screen session on the desktop. Spaces and other characters become `-` (screen names
/// can't contain them); the exact name is shown before you confirm.
struct RenameSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let desktop: Desktop
    let controller: DesktopController
    let current: String
    var onRenamed: (String) -> Void = { _ in }
    @State private var typed = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        let name = Validate.sessionNameSuggestion(typed)
        let taken = name != current && controller.sessions.contains { $0.name == name }
        let problem: String? = typed.trimmingCharacters(in: .whitespaces).isEmpty ? nil
            : name.isEmpty ? "Use letters, digits, - or _."
            : taken ? "A session called \(name) already exists on \(desktop.label)." : nil
        Form {
            TextField("Name", text: $typed, prompt: Text("api-server"))
                .onSubmit { if canSave(name, problem) { save(name) } }
            if !typed.isEmpty, name != typed.trimmingCharacters(in: .whitespaces), problem == nil {
                Text("Will be saved as \(name)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Text("Renames the screen session on \(desktop.label), so `screen -ls` and ssh see the new name too. It keeps running; windows attached to it stay attached, and project terminals using it follow the new name.")
                .font(.caption).foregroundStyle(.secondary)
            if let e = problem ?? error { Text(e).foregroundStyle(.red).font(.callout) }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onAppear { typed = current }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Rename") { save(name) }.disabled(!canSave(name, problem))
            }
        }
    }

    private func canSave(_ name: String, _ problem: String?) -> Bool {
        !working && problem == nil && !name.isEmpty && name != current && controller.state.isConnected
    }

    private func save(_ name: String) {
        working = true
        Task {
            error = await model.renameSession(on: desktop.id, from: current, to: name)
            working = false
            if error == nil { onRenamed(name); dismiss() }
        }
    }
}
