import Foundation
import Testing
@testable import DeskLinkCore

@Suite struct FileCommandTests {
    @Test func paths() {
        #expect(PosixPath.normalize("/a//b/./c/../d/") == "/a/b/d")
        #expect(PosixPath.parent("/a/b") == "/a")
        #expect(PosixPath.parent("/a") == "/")
        #expect(PosixPath.parent("/") == "/")
        #expect(PosixPath.name("/a/b c") == "b c")
        #expect(PosixPath.join("/a", "b") == "/a/b")
        #expect(PosixPath.breadcrumbs("/home/u").map(\.path) == ["/", "/home", "/home/u"])
        #expect(PosixPath.isSelfOrDescendant("/a/b/c", of: "/a/b"))
        #expect(PosixPath.isSelfOrDescendant("/a/b", of: "/a/b"))
        #expect(!PosixPath.isSelfOrDescendant("/a/bc", of: "/a/b"))
    }

    @Test func deleteGuard() {
        let home = "/home/alice"
        #expect(!PosixPath.isSafeToDelete("/", home: home))
        #expect(!PosixPath.isSafeToDelete("/etc", home: home))
        #expect(!PosixPath.isSafeToDelete("/home/alice/", home: home))
        #expect(!PosixPath.isSafeToDelete("/home/other", home: home))
        #expect(!PosixPath.isSafeToDelete("/local/home/x", home: home))
        #expect(!PosixPath.isSafeToDelete("/home/alice/..", home: home))
        #expect(PosixPath.isSafeToDelete("/home/alice/build", home: home))
        #expect(PosixPath.isSafeToDelete("/tmp/x", home: home))
    }

    @Test func parseListing() {
        let out = "/home/u\0d\td\t4096\t1700000000.5\tdrwxr-xr-x\tsrc\0f\tf\t12\t1700000001\t-rw-r--r--\ta\tb.txt\0l\td\t7\t1700000002\tlrwxrwxrwx\tlink\0l\tN\t3\t1\tlrwxrwxrwx\tdead\0"
        let p = RemoteFS.parseList(out)
        #expect(p?.dir == "/home/u")
        #expect(p?.entries.map(\.name) == ["src", "a\tb.txt", "link", "dead"])
        #expect(p?.entries.map(\.isDir) == [true, false, true, false])
        #expect(p?.entries[2].isSymlink == true)
        #expect(p?.entries[1].size == 12)
        #expect(RemoteFS.parseList("") == nil)
    }

    @Test func remoteCommandsQuote() {
        #expect(RemoteFS.list("/a b") .hasPrefix("cd -- '/a b' && "))
        #expect(RemoteFS.delete(["/tmp/a'b", "/tmp/-x"]) == #"rm -rf -- '/tmp/a'\''b' '/tmp/-x'"#)
        #expect(RemoteFS.transferWithin(["/a/x"], to: "/b", move: true, replace: true)
                == "rm -rf -- '/b/x' && mv -- '/a/x' '/b'/")
        #expect(RemoteFS.transferWithin(["/a/x"], to: "/b", move: false, replace: false) == "cp -a -- '/a/x' '/b'/")
        #expect(RemoteFS.tarCreate(in: "/d", names: ["-rf"]) == "tar -c -f - -C '/d' -- '-rf'")
    }

    @Test func localTarArgs() {
        let a = LocalTar.create(in: "/x", names: ["-n", "b"])
        #expect(a.suffix(2) == ["./-n", "./b"])
        #expect(a.contains("--no-mac-metadata"))
        #expect(LocalTar.extract(into: "/y") == ["-x", "-f", "-", "-C", "/y"])
    }

    @Test func fileRefRoundTrip() {
        let r = FileRef(location: .desktop(UUID()), path: "/home/u/f", isDir: false)
        #expect(FileRef.decode(r.encoded()) == r)
        #expect(r.parent == "/home/u")
    }
}
