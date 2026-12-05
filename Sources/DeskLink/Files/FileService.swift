import AppKit
import DeskLinkCore
import Foundation
import UniformTypeIdentifiers

struct FileItem: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDir: Bool
    var isSymlink: Bool
    var size: Int64
    var modified: Date?
    var kind: String

    var isHidden: Bool { name.hasPrefix(".") }
}

struct Place: Hashable, Codable {
    var location: FSLocation
    /// Absolute path. Empty means "home, not resolved yet".
    var path: String
}

struct FSError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    init(_ m: String) { message = m }
}

/// The two endpoints a byte stream can run between.
enum Endpoint {
    case mac
    case remote(host: String, socket: String)
}

/// File operations for both locations. Mac operations use FileManager; desktop operations run
/// shell commands over the desktop's control connection.
@MainActor
struct FileService {
    unowned let app: AppModel

    func controller(_ loc: FSLocation) -> DesktopController? {
        if case let .desktop(id) = loc { return app.controller(id) }
        return nil
    }

    func endpoint(_ loc: FSLocation) -> Endpoint? {
        switch loc {
        case .mac: return .mac
        case .desktop: return controller(loc).map { .remote(host: $0.host, socket: $0.socketPath) }
        }
    }

    func label(_ loc: FSLocation) -> String {
        switch loc {
        case .mac: return "Mac"
        case let .desktop(id): return app.desktop(id)?.label ?? "Desktop"
        }
    }

    private func remote(_ loc: FSLocation) throws -> DesktopController {
        guard let c = controller(loc) else { throw FSError("That desktop was removed.") }
        if c.state == .idle { c.connect() }
        return c
    }

    func home(_ loc: FSLocation) async throws -> String {
        switch loc {
        case .mac:
            return FileManager.default.homeDirectoryForCurrentUser.path
        case .desktop:
            let r = try await remote(loc).exec(RemoteFS.home)
            guard r.ok, r.out.hasPrefix("/") else { throw FSError(r.message) }
            return r.out
        }
    }

    /// Returns the resolved directory and its entries.
    func list(_ loc: FSLocation, _ path: String, showHidden: Bool) async throws -> (String, [FileItem]) {
        switch loc {
        case .mac:
            return try await Task.detached { try Self.listMac(path, showHidden: showHidden) }.value
        case .desktop:
            let r = try await remote(loc).exec(RemoteFS.list(path), timeout: 30)
            guard r.ok, let parsed = RemoteFS.parseList(r.out) else {
                throw FSError(r.ok ? "Could not read the folder listing." : r.message)
            }
            let items = parsed.entries
                .filter { showHidden || !$0.name.hasPrefix(".") }
                .map { e in
                    FileItem(name: e.name, path: PosixPath.join(parsed.dir, e.name), isDir: e.isDir,
                             isSymlink: e.isSymlink, size: e.size, modified: e.modified,
                             kind: e.isDir ? "Folder" : Self.kind(forName: e.name))
                }
            return (parsed.dir, items)
        }
    }

    nonisolated static func listMac(_ path: String, showHidden: Bool) throws -> (String, [FileItem]) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
                                      .localizedTypeDescriptionKey, .isPackageKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                               options: showHidden ? [] : [.skipsHiddenFiles])
        } catch {
            throw FSError(error.localizedDescription)
        }
        let items = urls.map { u -> FileItem in
            let v = try? u.resourceValues(forKeys: Set(keys))
            var isDir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
            let isLink = v?.isSymbolicLink ?? false
            if isLink {
                var d: ObjCBool = false
                if FileManager.default.fileExists(atPath: u.path, isDirectory: &d) { isDir = d.boolValue }
            }
            return FileItem(name: u.lastPathComponent, path: u.path, isDir: isDir, isSymlink: isLink,
                            size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate,
                            kind: v?.localizedTypeDescription ?? (isDir ? "Folder" : "Document"))
        }
        return (url.path, items)
    }

    nonisolated static func kind(forName name: String) -> String {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let t = UTType(filenameExtension: ext) else { return "Document" }
        return t.localizedDescription ?? "Document"
    }

    /// Creates "untitled folder" (or the next free variant) and returns its path.
    func newFolder(_ loc: FSLocation, in dir: String) async throws -> String {
        switch loc {
        case .mac:
            let fm = FileManager.default
            var name = "untitled folder", i = 2
            while fm.fileExists(atPath: PosixPath.join(dir, name)) { name = "untitled folder \(i)"; i += 1 }
            let p = PosixPath.join(dir, name)
            do { try fm.createDirectory(atPath: p, withIntermediateDirectories: false) } catch {
                throw FSError(error.localizedDescription)
            }
            return p
        case .desktop:
            let r = try await remote(loc).exec(RemoteFS.mkdirUntitled(in: dir))
            guard r.ok else { throw FSError(r.message) }
            return r.out
        }
    }

    func rename(_ loc: FSLocation, _ path: String, to newName: String) async throws {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw FSError("Names can't be empty or contain “/”.")
        }
        let dst = PosixPath.join(PosixPath.parent(path), name)
        switch loc {
        case .mac:
            do { try FileManager.default.moveItem(atPath: path, toPath: dst) } catch {
                throw FSError(error.localizedDescription)
            }
        case .desktop:
            let r = try await remote(loc).exec(RemoteFS.rename(path, to: dst))
            guard r.ok else { throw FSError(r.message) }
        }
    }

    /// Mac: moves to the Trash. Desktop: permanent (callers confirm first).
    func delete(_ loc: FSLocation, _ paths: [String]) async throws {
        switch loc {
        case .mac:
            try await NSWorkspace.shared.recycle(paths.map { URL(fileURLWithPath: $0) })
        case .desktop:
            let home = try await self.home(loc)
            if let bad = paths.first(where: { !PosixPath.isSafeToDelete($0, home: home) }) {
                throw FSError("Refusing to delete \(bad).")
            }
            let r = try await remote(loc).exec(RemoteFS.delete(paths), timeout: 120)
            guard r.ok else { throw FSError(r.message) }
        }
    }
}
