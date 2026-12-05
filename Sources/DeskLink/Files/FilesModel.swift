import AppKit
import DeskLinkCore
import Foundation
import Observation

@MainActor
@Observable
final class BrowserTab: Identifiable {
    let id = UUID()
    private(set) var place: Place
    var items: [FileItem] = []
    var loading = false
    var error: String?
    var selection: Set<String> = []
    var filter = ""
    private(set) var back: [Place] = []
    private(set) var forward: [Place] = []
    @ObservationIgnored private var loadToken = 0

    init(place: Place) { self.place = place }

    var location: FSLocation { place.location }
    var path: String { place.path }

    var visibleItems: [FileItem] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        return f.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(f) }
    }

    func title(_ files: FilesModel) -> String {
        place.path.isEmpty ? files.service.label(place.location) : PosixPath.name(place.path)
    }

    func go(_ p: Place, files: FilesModel, record: Bool = true) {
        if record, p != place, !place.path.isEmpty { back.append(place); forward.removeAll() }
        place = p
        selection = []
        filter = ""
        reload(files)
        files.saveTabs()
    }

    func goBack(_ files: FilesModel) {
        guard let p = back.popLast() else { return }
        forward.append(place)
        go(p, files: files, record: false)
    }

    func goForward(_ files: FilesModel) {
        guard let p = forward.popLast() else { return }
        back.append(place)
        go(p, files: files, record: false)
    }

    func goUp(_ files: FilesModel) {
        guard !place.path.isEmpty, place.path != "/" else { return }
        let child = place.path
        go(Place(location: place.location, path: PosixPath.parent(place.path)), files: files)
        selection = [child]
    }

    func reload(_ files: FilesModel, keepSelection: Bool = true) {
        loadToken += 1
        let token = loadToken
        let target = place
        loading = true
        Task {
            do {
                var path = target.path
                if path.isEmpty { path = try await files.service.home(target.location) }
                let (resolved, items) = try await files.service.list(target.location, path, showHidden: files.showHidden)
                guard token == loadToken else { return }
                if resolved != place.path { place = Place(location: target.location, path: resolved) }
                self.items = items
                if keepSelection { selection = selection.intersection(items.map(\.path)) }
                error = nil
            } catch {
                guard token == loadToken else { return }
                self.items = []
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}

@MainActor
@Observable
final class FilePane: Identifiable {
    let id = UUID()
    var tabs: [BrowserTab]
    var activeID: UUID

    init(tabs: [BrowserTab]) {
        self.tabs = tabs
        activeID = tabs[0].id
    }

    var active: BrowserTab { tabs.first { $0.id == activeID } ?? tabs[0] }
}

struct ConflictPrompt: Identifiable {
    let id = UUID()
    let names: [String]
    let destination: String
    let continuation: CheckedContinuation<ConflictChoice, Never>
}

enum ConflictChoice { case replace, skip, cancel }

@MainActor
@Observable
final class FilesModel {
    unowned let app: AppModel
    var panes: [FilePane] = []
    var focusedPaneID: UUID?
    var showHidden = UserDefaults.standard.bool(forKey: "files.showHidden") {
        didSet {
            UserDefaults.standard.set(showHidden, forKey: "files.showHidden")
            allTabs.forEach { $0.reload(self) }
        }
    }
    var jobs: [TransferJob] = []
    var conflict: ConflictPrompt?
    var alertMessage: String? {
        didSet { if let m = alertMessage { Self.log("ERROR \(m)") } }
    }

    var service: FileService { FileService(app: app) }
    var allTabs: [BrowserTab] { panes.flatMap(\.tabs) }

    init(app: AppModel) {
        self.app = app
        restoreTabs()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            // Finder may have changed Mac folders while we were in the background.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.allTabs.filter { $0.location == .mac }.forEach { $0.reload(self) }
            }
        }
    }

    // MARK: Panes and tabs

    var focusedPane: FilePane { panes.first { $0.id == focusedPaneID } ?? panes[0] }
    var focusedTab: BrowserTab { focusedPane.active }
    var isSplit: Bool { panes.count > 1 }

    func focus(_ pane: FilePane) { focusedPaneID = pane.id }

    func newTab(in pane: FilePane? = nil, place: Place? = nil) {
        let pane = pane ?? focusedPane
        let tab = BrowserTab(place: place ?? pane.active.place)
        pane.tabs.append(tab)
        pane.activeID = tab.id
        focus(pane)
        tab.reload(self)
        saveTabs()
    }

    func closeTab(_ tab: BrowserTab, in pane: FilePane) {
        guard let i = pane.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if pane.tabs.count == 1 {
            if panes.count > 1 { panes.removeAll { $0.id == pane.id }; focusedPaneID = panes[0].id }
            saveTabs()
            return
        }
        pane.tabs.remove(at: i)
        if pane.activeID == tab.id { pane.activeID = pane.tabs[min(i, pane.tabs.count - 1)].id }
        saveTabs()
    }

    func toggleSplit() {
        if isSplit {
            let keep = focusedPane
            panes = [keep]
        } else {
            let pane = FilePane(tabs: [BrowserTab(place: focusedTab.place)])
            panes.append(pane)
            pane.active.reload(self)
            focus(pane)
        }
        saveTabs()
    }

    func open(_ place: Place) {
        focusedTab.go(place, files: self)
    }

    func activate(_ item: FileItem, in tab: BrowserTab) {
        if item.isDir {
            tab.go(Place(location: tab.location, path: item.path), files: self)
        } else {
            openFile(FileRef(location: tab.location, path: item.path, isDir: false))
        }
    }

    /// Mac files open directly; desktop files are downloaded to a cache folder first.
    func openFile(_ ref: FileRef) {
        if ref.location == .mac {
            NSWorkspace.shared.open(URL(fileURLWithPath: ref.path))
            return
        }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeskLink/Open/\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Task {
            if await runTarJob([ref], to: Place(location: .mac, path: dir.path), title: "Opening \(ref.name)") {
                NSWorkspace.shared.open(dir.appendingPathComponent(ref.name))
            }
        }
    }

    func refresh(_ place: Place) {
        let norm = PosixPath.normalize(place.path)
        for t in allTabs where t.location == place.location && PosixPath.normalize(t.path) == norm {
            t.reload(self)
        }
    }

    // MARK: File operations

    func newFolder(in tab: BrowserTab) {
        guard !tab.path.isEmpty else { return }
        Task {
            do {
                let p = try await service.newFolder(tab.location, in: tab.path)
                refresh(tab.place)
                tab.selection = [p]
            } catch { alertMessage = error.localizedDescription }
        }
    }

    func rename(_ path: String, to name: String, in tab: BrowserTab) {
        Task {
            do {
                try await service.rename(tab.location, path, to: name)
                refresh(tab.place)
                tab.selection = [PosixPath.join(PosixPath.parent(path), name)]
            } catch { alertMessage = error.localizedDescription }
        }
    }

    func delete(_ paths: [String], in tab: BrowserTab) {
        Task {
            do {
                try await service.delete(tab.location, paths)
                refresh(tab.place)
            } catch { alertMessage = error.localizedDescription }
        }
    }

    // MARK: Drag and drop / transfers

    /// Finder semantics: same location → move (Option forces copy); different locations → copy.
    func handleDrop(_ refs: [FileRef], to dest: Place, forceCopy: Bool) {
        guard !dest.path.isEmpty, !refs.isEmpty else { return }
        Task { await transfer(refs, to: dest, forceCopy: forceCopy) }
    }

    func download(_ refs: [FileRef]) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].path
        handleDrop(refs, to: Place(location: .mac, path: downloads), forceCopy: true)
    }

    private func transfer(_ refs: [FileRef], to dest: Place, forceCopy: Bool) async {
        if let bad = refs.first(where: { $0.location == dest.location && $0.isDir
                                         && PosixPath.isSelfOrDescendant(dest.path, of: $0.path) }) {
            alertMessage = "Can't put “\(bad.name)” inside itself."
            return
        }
        var refs = refs.filter { !($0.location == dest.location && $0.parent == PosixPath.normalize(dest.path)) }
        guard !refs.isEmpty else { return }

        // Conflicts against a fresh listing of the destination.
        let existing: Set<String>
        do {
            existing = Set(try await service.list(dest.location, dest.path, showHidden: true).1.map(\.name))
        } catch {
            alertMessage = "Can't read the destination folder: \(error.localizedDescription)"
            return
        }
        let clashes = refs.map(\.name).filter(existing.contains)
        var replace = false
        if !clashes.isEmpty {
            switch await askConflict(clashes, dest: dest) {
            case .cancel: return
            case .skip: refs.removeAll { existing.contains($0.name) }
            case .replace: replace = true
            }
            guard !refs.isEmpty else { return }
        }

        // Group by source folder so each group is one operation.
        let groups = Dictionary(grouping: refs) { Place(location: $0.location, path: $0.parent) }
        for (src, group) in groups {
            let sameLocation = src.location == dest.location
            var move = sameLocation && !forceCopy
            if move, src.location == .mac, !Self.sameVolume(src.path, dest.path) { move = false }

            if sameLocation && src.location == .mac {
                await macTransfer(group, to: dest.path, move: move, replace: replace)
            } else if sameLocation, let c = service.controller(src.location) {
                let r = await c.exec(RemoteFS.transferWithin(group.map(\.path), to: dest.path, move: move, replace: replace),
                                     timeout: 3600)
                if !r.ok { alertMessage = r.message }
            } else {
                if replace { try? await service.delete(dest.location, group.map { PosixPath.join(dest.path, $0.name) }) }
                let title = group.count == 1 ? group[0].name : "\(group.count) items"
                _ = await runTarJob(group, to: dest, title: "Copying \(title)")
            }
            if move { refresh(src) }
        }
        refresh(dest)
    }

    private func macTransfer(_ refs: [FileRef], to destDir: String, move: Bool, replace: Bool) async {
        let fm = FileManager.default
        let result: String? = await Task.detached {
            for r in refs {
                let target = PosixPath.join(destDir, r.name)
                do {
                    if replace, fm.fileExists(atPath: target) {
                        try fm.trashItem(at: URL(fileURLWithPath: target), resultingItemURL: nil)
                    }
                    if move { try fm.moveItem(atPath: r.path, toPath: target) }
                    else { try fm.copyItem(atPath: r.path, toPath: target) }
                } catch { return error.localizedDescription }
            }
            return nil
        }.value
        if let result { alertMessage = result }
    }

    nonisolated static func sameVolume(_ a: String, _ b: String) -> Bool {
        let ka = try? URL(fileURLWithPath: a).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let kb = try? URL(fileURLWithPath: b).resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        guard let ka, let kb else { return false }
        return ka.isEqual(kb)
    }

    private func askConflict(_ names: [String], dest: Place) async -> ConflictChoice {
        await withCheckedContinuation { c in
            conflict = ConflictPrompt(names: names, destination: "\(service.label(dest.location)): \(dest.path)", continuation: c)
        }
    }

    func resolveConflict(_ choice: ConflictChoice) {
        conflict?.continuation.resume(returning: choice)
        conflict = nil
    }

    /// Streams `refs` (all in one folder) to `dest` with tar. Returns true on success.
    @discardableResult
    func runTarJob(_ refs: [FileRef], to dest: Place, title: String) async -> Bool {
        guard let first = refs.first, let from = service.endpoint(first.location), let to = service.endpoint(dest.location) else {
            alertMessage = "That desktop was removed."
            return false
        }
        let job = TransferJob(title: title, detail: "\(service.label(first.location)) → \(service.label(dest.location)): \(dest.path)")
        Self.log("START \(title): \(refs.map(\.path).joined(separator: ", ")) [\(service.label(first.location))] → \(dest.path) [\(service.label(dest.location))]")
        jobs.insert(job, at: 0)
        let pipe = TarPipe(from: from, srcDir: first.parent, names: refs.map(\.name), to: to, destDir: dest.path)
        job.cancelHandler = { pipe.cancel() }
        Task { job.total = await self.totalSize(refs) }

        let err: String? = await Task.detached {
            pipe.run { bytes in Task { @MainActor in job.bytes = bytes } }
        }.value
        if job.state == .running { job.state = err.map { .failed($0) } ?? .done }
        Self.log("\(err == nil ? "DONE" : job.state == .cancelled ? "CANCELLED" : "FAILED") \(title)\(err.map { ": \($0)" } ?? "") (\(job.bytes) bytes)")
        if let err, job.state != .cancelled { alertMessage = "\(title) failed: \(err)" }
        return err == nil
    }

    private func totalSize(_ refs: [FileRef]) async -> Int64? {
        guard let first = refs.first else { return nil }
        switch first.location {
        case .mac:
            return await Task.detached {
                var total: Int64 = 0
                for r in refs {
                    if !r.isDir {
                        total += Int64((try? URL(fileURLWithPath: r.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                        continue
                    }
                    let e = FileManager.default.enumerator(at: URL(fileURLWithPath: r.path), includingPropertiesForKeys: [.fileSizeKey])
                    while let u = e?.nextObject() as? URL {
                        total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    }
                }
                return total
            }.value
        case .desktop:
            guard let c = service.controller(first.location) else { return nil }
            let r = await c.exec(RemoteFS.size(in: first.parent, names: refs.map(\.name)), timeout: 120)
            return Int64(r.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Finder asked for a dragged desktop item: download into a staging folder, then move it to
    /// the exact URL Finder chose (it may have renamed it to avoid a clash).
    nonisolated func writePromise(_ ref: FileRef, to url: URL, completion: @escaping (Error?) -> Void) {
        Self.log("PROMISE requested for \(ref.path) → \(url.path)")
        Task { @MainActor in
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent("desklink-promise-\(UUID().uuidString)")
            do { try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true) } catch {
                completion(error); return
            }
            let ok = await runTarJob([ref], to: Place(location: .mac, path: staging.path), title: "Copying \(ref.name) to Finder")
            defer { try? FileManager.default.removeItem(at: staging) }
            guard ok else { Self.log("FAILED promise \(ref.path) → \(url.path): download failed"); completion(FSError("Download failed")); return }
            do {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                try FileManager.default.moveItem(at: staging.appendingPathComponent(ref.name), to: url)
                Self.log("DONE promise \(ref.path) → \(url.path)")
                completion(nil)
            } catch {
                Self.log("FAILED promise \(ref.path) → \(url.path): \(error.localizedDescription)")
                completion(error)
            }
        }
    }

    func clearFinishedJobs() { jobs.removeAll { $0.state != .running } }

    /// Appends to ~/Library/Logs/DeskLink/transfers.log (shown with "Show Transfer Log").
    nonisolated static func log(_ line: String) {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DeskLink", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("transfers.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let data = Data("\(stamp) \(line)\n".utf8)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DeskLink/transfers.log")
    }

    // MARK: Persistence

    private struct SavedPane: Codable { var places: [Place]; var active: Int }

    func saveTabs() {
        let saved = panes.map { p in
            SavedPane(places: p.tabs.map(\.place), active: p.tabs.firstIndex { $0.id == p.activeID } ?? 0)
        }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "files.tabs") }
    }

    private func restoreTabs() {
        let valid: (Place) -> Bool = { [app] p in
            if case let .desktop(id) = p.location { return app.desktop(id) != nil }
            return true
        }
        if let data = UserDefaults.standard.data(forKey: "files.tabs"),
           let saved = try? JSONDecoder().decode([SavedPane].self, from: data) {
            panes = saved.prefix(2).compactMap { s in
                let tabs = s.places.filter(valid).map { BrowserTab(place: $0) }
                guard !tabs.isEmpty else { return nil }
                let pane = FilePane(tabs: tabs)
                pane.activeID = tabs[min(max(s.active, 0), tabs.count - 1)].id
                return pane
            }
        }
        if panes.isEmpty {
            var tabs = [BrowserTab(place: Place(location: .mac, path: ""))]
            if let d = app.desktops.first { tabs.append(BrowserTab(place: Place(location: .desktop(d.id), path: ""))) }
            panes = [FilePane(tabs: tabs)]
        }
        focusedPaneID = panes[0].id
    }

    /// Called when the Files window appears.
    func loadAll() {
        allTabs.filter { $0.items.isEmpty && !$0.loading }.forEach { $0.reload(self) }
    }

    func desktopRemoved(_ id: UUID) {
        for pane in panes {
            for tab in pane.tabs where tab.location == .desktop(id) {
                tab.go(Place(location: .mac, path: ""), files: self, record: false)
            }
        }
    }
}
