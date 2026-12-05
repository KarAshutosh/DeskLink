import AppKit
import DeskLinkCore
import SwiftUI
import UniformTypeIdentifiers

struct FilesWindow: View {
    @Environment(AppModel.self) private var app
    @State private var showTransfers = false
    @State private var showGoTo = false

    var body: some View {
        let files = app.files!
        splitView(files)
        .sheet(isPresented: $showGoTo) { GoToSheet(files: files) }
        .alert(item: Binding(get: { files.conflict }, set: { _ in })) { c in
            Alert(title: Text(c.names.count == 1 ? "“\(c.names[0])” already exists" : "\(c.names.count) items already exist"),
                  message: Text("In \(c.destination). Replace them? Replaced items on a desktop are deleted permanently; on the Mac they go to the Trash."),
                  primaryButton: .destructive(Text("Replace")) { files.resolveConflict(.replace) },
                  secondaryButton: .default(Text("Skip")) { files.resolveConflict(.skip) })
        }
        .alert("Something went wrong", isPresented: Binding(get: { files.alertMessage != nil },
                                                            set: { if !$0 { files.alertMessage = nil } })) {
            Button("OK") { files.alertMessage = nil }
        } message: { Text(files.alertMessage ?? "") }
        .onAppear { files.loadAll() }
        .onChange(of: files.isSplit) { _, _ in if files.isSplit && showTransfers { showTransfers = false } }
        .onChange(of: files.jobs.count) { old, new in if new > old { showTransfers = true } }
    }

    // The window and its toolbar are built apart from the rest of `body`: all inline in `body`, Swift 6.3 can't
    // type-check the window ("unable to type-check this expression in reasonable time").
    private func splitView(_ files: FilesModel) -> some View {
        NavigationSplitView {
            FilesSidebar(files: files)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } detail: {
            HSplitView {
                ForEach(files.panes) { pane in
                    PaneView(files: files, pane: pane)
                        .frame(minWidth: 380)
                }
            }
        }
        .navigationTitle(files.focusedTab.title(files))
        .toolbar { toolbarItems(files) }
    }

    @ToolbarContentBuilder
    private func toolbarItems(_ files: FilesModel) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { files.focusedTab.goBack(files) } label: { Image(systemName: "chevron.left") }
                .help("Back").keyboardShortcut("[", modifiers: .command)
                .disabled(files.focusedTab.back.isEmpty)
            Button { files.focusedTab.goForward(files) } label: { Image(systemName: "chevron.right") }
                .help("Forward").keyboardShortcut("]", modifiers: .command)
                .disabled(files.focusedTab.forward.isEmpty)
        }
        ToolbarItemGroup {
            Button { files.newFolder(in: files.focusedTab) } label: { Image(systemName: "folder.badge.plus") }
                .help("New Folder (⇧⌘N)").keyboardShortcut("n", modifiers: [.command, .shift])
            Button { files.focusedTab.reload(files) } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh (⌘R)").keyboardShortcut("r", modifiers: .command)
            Button { showGoTo = true } label: { Image(systemName: "arrow.right.circle") }
                .help("Go to Folder (⇧⌘G)").keyboardShortcut("g", modifiers: [.command, .shift])
            Toggle(isOn: Binding(get: { files.showHidden }, set: { files.showHidden = $0 })) {
                Image(systemName: files.showHidden ? "eye" : "eye.slash")
            }
            .help("Show Hidden Files (⇧⌘.)").keyboardShortcut(".", modifiers: [.command, .shift])
            Button { files.newTab() } label: { Image(systemName: "plus.square.on.square") }
                .help("New Tab (⌘T)").keyboardShortcut("t", modifiers: .command)
            Toggle(isOn: Binding(get: { files.isSplit }, set: { _ in files.toggleSplit() })) {
                Image(systemName: "rectangle.split.2x1")
            }
            .help("Side-by-side panes (⌥⌘S)").keyboardShortcut("s", modifiers: [.command, .option])
            Button { showTransfers.toggle() } label: {
                let running = files.jobs.filter { $0.state == .running }.count
                Image(systemName: running > 0 ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle")
                    .symbolEffect(.pulse, isActive: running > 0)
            }
            .help("Transfers")
            .popover(isPresented: $showTransfers, arrowEdge: .bottom) { TransfersView(files: files) }
        }
    }
}

// MARK: Sidebar

struct FilesSidebar: View {
    @Environment(AppModel.self) private var app
    let files: FilesModel

    private var macPlaces: [(String, String, String)] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        return [
            ("Home", "house", home),
            ("Desktop", "menubar.dock.rectangle", fm.urls(for: .desktopDirectory, in: .userDomainMask)[0].path),
            ("Documents", "doc", fm.urls(for: .documentDirectory, in: .userDomainMask)[0].path),
            ("Downloads", "arrow.down.circle", fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path),
        ]
    }

    var body: some View {
        List {
            Section("Mac") {
                ForEach(macPlaces, id: \.2) { name, icon, path in
                    row(name, icon: icon, place: Place(location: .mac, path: path))
                }
            }
            Section("Desktops") {
                ForEach(app.desktops) { d in
                    HStack {
                        row(d.label, icon: "desktopcomputer", place: Place(location: .desktop(d.id), path: ""))
                        Spacer()
                        if let c = app.controller(d.id) { StatusDot(state: c.state) }
                    }
                    .contextMenu {
                        Button("Open in New Tab") { files.newTab(place: Place(location: .desktop(d.id), path: "")) }
                        Button("Open /tmp") { files.open(Place(location: .desktop(d.id), path: "/tmp")) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ name: String, icon: String, place: Place) -> some View {
        let active = files.focusedTab.location == place.location
            && (place.path.isEmpty ? false : PosixPath.normalize(files.focusedTab.path) == PosixPath.normalize(place.path))
        return Button {
            files.open(place)
        } label: {
            Label(name, systemImage: icon).fontWeight(active ? .semibold : .regular)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Pane

struct PaneView: View {
    let files: FilesModel
    let pane: FilePane
    @State private var renaming: FileItem?
    @State private var newName = ""
    @State private var confirmDelete: [FileItem] = []

    var body: some View {
        let tab = pane.active
        let focused = files.focusedPaneID == pane.id
        VStack(spacing: 0) {
            TabStrip(files: files, pane: pane, focused: focused)
            PathBar(files: files, tab: tab)
            Divider()
            ZStack {
                FileTableView(tab: tab, items: tab.visibleItems, actions: actions(tab))
                    .id(tab.id)
                if let err = tab.error {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                        Text(err).multilineTextAlignment(.center).textSelection(.enabled)
                        Button("Try Again") { tab.reload(files) }
                    }
                    .padding().frame(maxWidth: 420)
                } else if tab.loading && tab.items.isEmpty {
                    ProgressView()
                } else if !tab.loading && tab.items.isEmpty {
                    Text("Empty folder.\nDrag files here from Finder or another tab.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
            }
            Divider()
            StatusBar(files: files, tab: tab)
        }
        .overlay(alignment: .top) {
            if focused && files.isSplit { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                if let r = renaming, newName != r.name { files.rename(r.path, to: newName, in: tab) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { !confirmDelete.isEmpty },
                                                              set: { if !$0 { confirmDelete = [] } })) {
            Button("Delete Permanently", role: .destructive) {
                files.delete(confirmDelete.map(\.path), in: tab)
                confirmDelete = []
            }
        } message: {
            Text("Remote desktops have no Trash. This can't be undone.")
        }
    }

    private var deleteTitle: String {
        confirmDelete.count == 1 ? "Delete “\(confirmDelete[0].name)” permanently?" : "Delete \(confirmDelete.count) items permanently?"
    }

    private func actions(_ tab: BrowserTab) -> FileTableActions {
        FileTableActions(
            open: { files.activate($0, in: tab) },
            drop: { refs, dest, copy in files.handleDrop(refs, to: Place(location: tab.location, path: dest), forceCopy: copy) },
            rename: { item in newName = item.name; renaming = item },
            delete: { items in
                if tab.location == .mac { files.delete(items.map(\.path), in: tab) } else { confirmDelete = items }
            },
            newFolder: { files.newFolder(in: tab) },
            goUp: { tab.goUp(files) },
            download: { items in files.download(items.map { FileRef(location: tab.location, path: $0.path, isDir: $0.isDir) }) },
            focus: { files.focus(pane) },
            promise: { ref, url, done in files.writePromise(ref, to: url, completion: done) }
        )
    }
}

struct TabStrip: View {
    let files: FilesModel
    let pane: FilePane
    let focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
                    ForEach(pane.tabs) { tab in
                        TabButton(files: files, pane: pane, tab: tab, active: tab.id == pane.activeID)
                    }
                }
            }
            Button { files.newTab(in: pane) } label: { Image(systemName: "plus").frame(width: 26, height: 26) }
                .buttonStyle(.borderless)
                .help("New Tab")
        }
        .padding(.horizontal, 4)
        .frame(height: 30)
        .background(Color(nsColor: focused ? .underPageBackgroundColor : .windowBackgroundColor))
    }
}

struct TabButton: View {
    let files: FilesModel
    let pane: FilePane
    let tab: BrowserTab
    let active: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: tab.location == .mac ? "laptopcomputer" : "desktopcomputer")
                .font(.caption).foregroundStyle(.secondary)
            Text(tab.title(files)).lineLimit(1)
            if tab.location != .mac {
                Text(files.service.label(tab.location)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Button { files.closeTab(tab, in: pane) } label: { Image(systemName: "xmark").font(.caption2) }
                .buttonStyle(.borderless)
                .opacity(hovering || active ? 1 : 0)
                .disabled(pane.tabs.count == 1 && !files.isSplit)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .frame(minWidth: 110, maxWidth: 240)
        .background(RoundedRectangle(cornerRadius: 6).fill(active ? Color(nsColor: .controlBackgroundColor) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? Color.secondary.opacity(0.25) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { pane.activeID = tab.id; files.focus(pane); files.saveTabs() }
        .onHover { hovering = $0 }
        .help("\(files.service.label(tab.location)): \(tab.path)")
        .contextMenu {
            Button("Duplicate Tab") { files.newTab(in: pane, place: tab.place) }
            Button("Close Tab") { files.closeTab(tab, in: pane) }
        }
        // Like Finder: hovering a drag over a tab switches to it; then drop into the list.
        // Only DeskLink's own drag type is declared, so SwiftUI never asks for (downloads) a promised file.
        .onDrop(of: [.deskLinkRef], delegate: TabHoverDelegate {
            pane.activeID = tab.id
            files.focus(pane)
        })
    }
}

struct PathBar: View {
    let files: FilesModel
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 6) {
            Button { tab.goUp(files) } label: { Image(systemName: "arrow.turn.left.up") }
                .buttonStyle(.borderless).help("Enclosing Folder (⌘↑)")
                .disabled(tab.path.isEmpty || tab.path == "/")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    Text(files.service.label(tab.location)).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(Array(PosixPath.breadcrumbs(tab.path.isEmpty ? "/" : tab.path).enumerated()), id: \.offset) { i, crumb in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                        Button(crumb.name) { tab.go(Place(location: tab.location, path: crumb.path), files: files) }
                            .buttonStyle(.borderless)
                            .font(.callout)
                    }
                }
            }
            if tab.loading { ProgressView().controlSize(.small) }
            TextField("Filter", text: Binding(get: { tab.filter }, set: { tab.filter = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }
}

struct StatusBar: View {
    let files: FilesModel
    let tab: BrowserTab

    var body: some View {
        let sel = tab.items.filter { tab.selection.contains($0.path) }
        let bytes = sel.filter { !$0.isDir }.reduce(Int64(0)) { $0 + $1.size }
        HStack {
            Text(sel.isEmpty ? "\(tab.visibleItems.count) items"
                 : "\(sel.count) of \(tab.visibleItems.count) selected" + (bytes > 0 ? ", \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))" : ""))
            Spacer()
            if let job = files.jobs.first(where: { $0.state == .running }) {
                Text(job.title).lineLimit(1)
                if let f = job.fraction { ProgressView(value: f).frame(width: 90) } else { ProgressView().controlSize(.mini) }
            }
            Text(tab.location == .mac ? "Drag ⌥ to copy" : "Drag to Finder to download")
                .foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
    }
}

// MARK: Transfers / Go to

struct TransfersView: View {
    let files: FilesModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Transfers").font(.headline)
                Spacer()
                Button("Show Log") { NSWorkspace.shared.open(FilesModel.logURL) }
                Button("Clear Finished") { files.clearFinishedJobs() }
                    .disabled(!files.jobs.contains { $0.state != .running })
            }
            if files.jobs.isEmpty {
                Text("No transfers yet.").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(files.jobs) { job in JobRow(job: job) }
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(14)
        .frame(width: 420)
    }
}

struct JobRow: View {
    let job: TransferJob

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(job.title).lineLimit(1)
                Spacer()
                switch job.state {
                case .running:
                    Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .cancelled: Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                }
            }
            if job.state == .running {
                if let f = job.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
            }
            HStack {
                Text(job.detail).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(progressText)
            }
            .font(.caption).foregroundStyle(.secondary)
            if case let .failed(msg) = job.state {
                Text(msg).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }
    }

    private var progressText: String {
        let done = ByteCountFormatter.string(fromByteCount: job.bytes, countStyle: .file)
        guard let t = job.total, t > 0 else { return done }
        return "\(done) of \(ByteCountFormatter.string(fromByteCount: t, countStyle: .file))"
    }
}

struct GoToSheet: View {
    let files: FilesModel
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""

    var body: some View {
        let tab = files.focusedTab
        Form {
            TextField("Go to folder on \(files.service.label(tab.location))", text: $path, prompt: Text("/home/you/src"))
                .onSubmit(go)
            Text("Absolute path, or ~/… for the home folder.").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onAppear { path = tab.path }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Go", action: go).disabled(path.isEmpty) }
        }
    }

    private func go() {
        let tab = files.focusedTab
        var p = path.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return }
        if p == "~" { p = "" }
        else if p.hasPrefix("~/") {
            // Resolve against the current location's home.
            let rest = String(p.dropFirst(2))
            Task {
                if let home = try? await files.service.home(tab.location) {
                    tab.go(Place(location: tab.location, path: PosixPath.join(home, rest)), files: files)
                }
            }
            dismiss()
            return
        } else if !p.hasPrefix("/") {
            p = PosixPath.join(tab.path, p)
        }
        tab.go(Place(location: tab.location, path: p), files: files)
        dismiss()
    }
}

// MARK: Drop delegate for tabs, breadcrumbs and sidebar

extension UTType {
    static let deskLinkRef = UTType(exportedAs: FileRef.pasteboardType, conformingTo: .data)
}

/// Switches to a tab when a DeskLink drag hovers over it. Never accepts the drop itself.
struct TabHoverDelegate: DropDelegate {
    let onHover: () -> Void

    final class HoverTimer: @unchecked Sendable {
        static let shared = HoverTimer()
        var work: DispatchWorkItem?
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.deskLinkRef]) }

    func dropEntered(info: DropInfo) {
        HoverTimer.shared.work?.cancel()
        let w = DispatchWorkItem { onHover() }
        HoverTimer.shared.work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    func dropExited(info: DropInfo) { HoverTimer.shared.work?.cancel() }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .forbidden) }

    func performDrop(info: DropInfo) -> Bool {
        HoverTimer.shared.work?.cancel()
        onHover()
        return false
    }
}
