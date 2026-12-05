import Foundation

/// Where a file lives: on this Mac or on one of the configured desktops.
public enum FSLocation: Hashable, Codable, Sendable {
    case mac
    case desktop(UUID)
}

/// A file reference carried on the drag pasteboard between DeskLink tabs/panes.
public struct FileRef: Codable, Hashable, Sendable {
    public var location: FSLocation
    public var path: String
    public var isDir: Bool

    public init(location: FSLocation, path: String, isDir: Bool) {
        self.location = location
        self.path = path
        self.isDir = isDir
    }

    public var name: String { PosixPath.name(path) }
    public var parent: String { PosixPath.parent(path) }

    public static let pasteboardType = "local.desklink.fileref"

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }
    public static func decode(_ data: Data) -> FileRef? { try? JSONDecoder().decode(FileRef.self, from: data) }
}

/// String-based POSIX path helpers (remote paths aren't local URLs).
public enum PosixPath {
    public static func normalize(_ p: String) -> String {
        var parts: [Substring] = []
        for c in p.split(separator: "/") {
            if c == "." || c.isEmpty { continue }
            if c == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(c)
        }
        return "/" + parts.joined(separator: "/")
    }

    public static func name(_ p: String) -> String {
        let n = normalize(p)
        return n == "/" ? "/" : String(n.split(separator: "/").last ?? "")
    }

    public static func parent(_ p: String) -> String {
        let n = normalize(p)
        guard n != "/", let i = n.lastIndex(of: "/") else { return "/" }
        return i == n.startIndex ? "/" : String(n[..<i])
    }

    public static func join(_ dir: String, _ name: String) -> String {
        normalize(dir + "/" + name)
    }

    /// `/a/b` → [("/", "/"), ("a", "/a"), ("b", "/a/b")]
    public static func breadcrumbs(_ p: String) -> [(name: String, path: String)] {
        var out: [(String, String)] = [("/", "/")]
        var acc = ""
        for c in normalize(p).split(separator: "/") {
            acc += "/" + c
            out.append((String(c), acc))
        }
        return out
    }

    /// `dest` is `src` or inside it (can't move/copy a folder into itself).
    public static func isSelfOrDescendant(_ dest: String, of src: String) -> Bool {
        let d = normalize(dest), s = normalize(src)
        return d == s || d.hasPrefix(s == "/" ? "/" : s + "/")
    }

    /// Guard for permanent remote deletion: never `/`, a top-level directory, a home directory
    /// (`/home/<user>`, `/local/home/<user>`), or the user's own home.
    public static func isSafeToDelete(_ p: String, home: String) -> Bool {
        let n = normalize(p)
        let comps = n.split(separator: "/")
        if n == "/" || n == normalize(home) || comps.count < 2 { return false }
        if comps.count == 2 && comps[0] == "home" { return false }
        if comps.count == 3 && comps[0] == "local" && comps[1] == "home" { return false }
        return true
    }
}

/// Remote shell command strings for the file browser. All paths are single-quoted.
public enum RemoteFS {
    public static let home = #"printf '%s' "$HOME""#

    /// Prints the resolved directory, then one NUL-terminated record per entry:
    /// type, target type, size, mtime, mode, name (name last so tabs in names are safe).
    public static func list(_ dir: String) -> String {
        "cd -- \(shellQuote(dir)) && printf '%s\\0' \"$PWD\" && find . -mindepth 1 -maxdepth 1 -printf '%y\\t%Y\\t%s\\t%T@\\t%M\\t%P\\0'"
    }

    public static func mkdir(_ path: String) -> String {
        "mkdir -- \(shellQuote(path))"
    }

    /// Next free "untitled folder[ N]" name in `dir`, created atomically-ish, path printed.
    public static func mkdirUntitled(in dir: String) -> String {
        let d = shellQuote(dir)
        return "cd -- \(d) && n='untitled folder'; i=2; while [ -e \"$n\" ]; do n=\"untitled folder $i\"; i=$((i+1)); done; mkdir -- \"$n\" && printf '%s' \"$PWD/$n\""
    }

    public static func rename(_ src: String, to dst: String) -> String {
        "if [ -e \(shellQuote(dst)) ]; then echo 'An item with that name already exists.' >&2; exit 1; fi; mv -- \(shellQuote(src)) \(shellQuote(dst))"
    }

    public static func delete(_ paths: [String]) -> String {
        "rm -rf -- " + paths.map(shellQuote).joined(separator: " ")
    }

    /// Same-host move or copy into `destDir`. `replace` removes same-named items in `destDir` first.
    public static func transferWithin(_ sources: [String], to destDir: String, move: Bool, replace: Bool) -> String {
        sources.map { src in
            let target = PosixPath.join(destDir, PosixPath.name(src))
            let pre = replace ? "rm -rf -- \(shellQuote(target)) && " : ""
            let op = move ? "mv -- \(shellQuote(src)) \(shellQuote(destDir))/"
                          : "cp -a -- \(shellQuote(src)) \(shellQuote(destDir))/"
            return pre + op
        }.joined(separator: " && ")
    }

    /// Apparent size in bytes of `names` inside `dir`.
    public static func size(in dir: String, names: [String]) -> String {
        "cd -- \(shellQuote(dir)) && du -sb -- \(names.map(shellQuote).joined(separator: " ")) 2>/dev/null | awk '{s+=$1} END {print s+0}'"
    }

    public static func tarCreate(in dir: String, names: [String]) -> String {
        "tar -c -f - -C \(shellQuote(dir)) -- \(names.map(shellQuote).joined(separator: " "))"
    }

    public static func tarExtract(into dir: String) -> String {
        "tar -x -f - --warning=no-unknown-keyword -C \(shellQuote(dir))"
    }

    public struct Entry: Hashable, Sendable {
        public var name: String
        public var isDir: Bool
        public var isSymlink: Bool
        public var size: Int64
        public var modified: Date?
        public var mode: String
    }

    public static func parseList(_ output: String) -> (dir: String, entries: [Entry])? {
        var records = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        if records.last == "" { records.removeLast() }
        guard let dir = records.first, dir.hasPrefix("/") else { return nil }
        let entries = records.dropFirst().compactMap { rec -> Entry? in
            let f = rec.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 6, !f[5].isEmpty else { return nil }
            let isLink = f[0] == "l"
            let isDir = f[0] == "d" || (isLink && f[1] == "d")
            return Entry(name: f[5], isDir: isDir, isSymlink: isLink, size: Int64(f[2]) ?? 0,
                         modified: Double(f[3]).map { Date(timeIntervalSince1970: $0) }, mode: f[4])
        }
        return (dir, entries)
    }
}

/// Local bsdtar arguments. No macOS metadata/xattrs/ACLs so GNU tar on Linux extracts cleanly.
public enum LocalTar {
    public static func create(in dir: String, names: [String]) -> [String] {
        ["-c", "-f", "-", "--no-mac-metadata", "--no-xattrs", "--no-acls", "-C", dir] + names.map { "./" + $0 }
    }

    public static func extract(into dir: String) -> [String] {
        ["-x", "-f", "-", "-C", dir]
    }
}
