import CryptoKit
import Foundation
import Testing
@testable import DeskLinkCore

@Suite struct ValidationTests {
    @Test func hosts() {
        #expect(Validate.host("devbox-1.us-east-1.example.com"))
        #expect(!Validate.host("-oProxyCommand=evil"))
        #expect(!Validate.host("host;rm -rf ~"))
        #expect(!Validate.host("user@host"))
        #expect(!Validate.host(""))
    }

    @Test func sessionNames() {
        #expect(Validate.sessionName("build_1-a"))
        #expect(!Validate.sessionName("a.b"))
        #expect(!Validate.sessionName("a:b"))
        #expect(Validate.sessionName("-t"))  // leading dash is fine: always passed quoted after -s/-t
        #expect(!Validate.sessionName("x y"))
        #expect(!Validate.sessionName(String(repeating: "a", count: 65)))
    }

    @Test func ports() {
        #expect(!Validate.macPort(80))
        #expect(Validate.macPort(8080))
        #expect(Validate.desktopPort(80))
        #expect(!Validate.desktopPort(0))
        #expect(!Validate.desktopPort(70000))
    }

    @Test func labels() {
        #expect(defaultLabel(forHost: "devbox-1.us-east-1.example.com") == "devbox-1")
        #expect(defaultLabel(forHost: "myserver") == "myserver")
        #expect(Validate.label(defaultLabel(forHost: "build.example.com")))
        #expect(!Validate.label("../etc"))
    }

    @Test func quoting() {
        #expect(shellQuote("it's") == #"'it'\''s'"#)
        #expect(shellQuote("$(rm -rf ~)") == "'$(rm -rf ~)'")
    }
}

@Suite struct CommandTests {
    let host = "devbox.example.com"
    let sock = "/tmp/s"

    @Test func forwardsBindLoopbackOnly() {
        let l = PortForward(direction: .desktopToMac, macPort: 18080, desktopPort: 8080)
        let r = PortForward(direction: .macToDesktop, macPort: 5432, desktopPort: 15432)
        #expect(SSHArgs.forwardSpec(l) == ["-L", "127.0.0.1:18080:localhost:8080"])
        #expect(SSHArgs.forwardSpec(r) == ["-R", "127.0.0.1:15432:localhost:5432"])
        #expect(SSHArgs.forwardOp("forward", l, host: host, socket: sock)
                == ["-S", sock, "-O", "forward", "-L", "127.0.0.1:18080:localhost:8080", host])
        for args in [SSHArgs.forwardSpec(l), SSHArgs.forwardSpec(r), SSHArgs.master(host: host, socket: sock)] {
            let joined = args.joined(separator: " ")
            #expect(!joined.contains("0.0.0.0"))
            #expect(!joined.contains("GatewayPorts"))
            #expect(!joined.contains("*:"))
        }
    }

    @Test func masterArgs() {
        let a = SSHArgs.master(host: host, socket: sock)
        #expect(a.first == "-M")
        #expect(a.last == host)
        #expect(a.contains("BatchMode=yes"))
    }

    @Test func screenNewEncodesCommand() {
        let s = ScreenCommands.new(name: "build", directory: "~/ws", command: "echo 'hi' && make")
        let b64 = Data("echo 'hi' && make".utf8).base64EncodedString()
        #expect(s == "bash ~/.desklink/bin/dl-screen new 'build' '~/ws' '\(b64)'")
        #expect(ScreenCommands.new(name: "x", command: "  ") == "bash ~/.desklink/bin/dl-screen new 'x' '~'")
        #expect(ScreenCommands.open(name: "a", directory: "/w x") == "bash ~/.desklink/bin/dl-screen open 'a' '/w x'")
        #expect(ScreenCommands.newShell() == "bash ~/.desklink/bin/dl-screen shell '~'")
    }

    @Test func sessionRename() {
        #expect(ScreenCommands.rename(from: "shell-3", to: "api-server") == "bash ~/.desklink/bin/dl-screen rename 'shell-3' 'api-server'")
        #expect(Validate.sessionNameSuggestion("  My API server ") == "My-API-server")
        #expect(Validate.sessionNameSuggestion("claude: fix #42!") == "claude-fix-42")
        #expect(Validate.sessionNameSuggestion("ünïcode ☃") == "n-code")
        #expect(Validate.sessionNameSuggestion("---") == "")
        #expect(Validate.sessionNameSuggestion(String(repeating: "a", count: 80)).count == 64)
        for n in ["My API server", "claude: fix #42!", "a b c"] { #expect(Validate.sessionName(Validate.sessionNameSuggestion(n))) }
    }

    @Test func screenInstallChecksContentHash() {
        let script = "#!/bin/bash\n# dl-screen version 7\necho hi\n"
        let c = ScreenCommands.install(script: script)
        let sha = SHA256.hash(data: Data(script.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(c.contains("[ \"$(sha256sum ~/.desklink/bin/dl-screen 2>/dev/null | cut -d' ' -f1)\" = \(sha) ]"))
        #expect(c.contains(Data(script.utf8).base64EncodedString()))
        #expect(c.hasSuffix("bash ~/.desklink/bin/dl-screen ensure"))
    }

    @Test func parseSessions() {
        let out = "L|build|1700000000|1|0\nL|claude-1|1700000100|0|1\nE|old|1700000200|1|/home/a/ws\nL|bad.name|1|0|0\n\n"
        let s = ScreenSession.parse(out)
        #expect(s.map(\.name) == ["build", "claude-1", "old"])
        #expect(s[0].running && s[0].attached && !s[0].claude)
        #expect(s[1].claude && s[1].date == Date(timeIntervalSince1970: 1700000100))
        #expect(!s[2].running && s[2].claude && s[2].directory == "/home/a/ws")
    }

    @Test func projectSessionNames() {
        #expect(Project.sessionName(project: "My API", terminal: "Server #1", taken: []) == "p-my-api-server-1")
        #expect(Project.sessionName(project: "x", terminal: "y", taken: ["p-x-y", "p-x-y-2"]) == "p-x-y-3")
        #expect(Validate.sessionName(Project.sessionName(project: "Ünïcode ☃", terminal: "", taken: [])))
    }

    @Test func sanitizeDropsOrphanTerminals() {
        let d = Desktop(host: "good.example.com", label: "good")
        let p = Project(name: "P", terminals: [
            ProjectTerminal(name: "a", desktopID: d.id, directory: "~", sessionName: "p-p-a"),
            ProjectTerminal(name: "dup", desktopID: d.id, directory: "~", sessionName: "p-p-a"),
            ProjectTerminal(name: "gone", desktopID: UUID(), directory: "~", sessionName: "p-p-b"),
            ProjectTerminal(name: "bad", desktopID: d.id, directory: "~", sessionName: "a.b"),
        ])
        let out = AppConfig(desktops: [d], projects: [p]).sanitized()
        #expect(out.projects[0].terminals.map(\.name) == ["a"])
    }

    @Test func configWithoutProjectsDecodes() throws {
        let json = #"{"desktops":[]}"#
        let cfg = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(cfg.projects.isEmpty)
    }

    @Test func parsePorts() {
        let out = """
        0.0.0.0:3027
        127.0.0.1:8444 users:(("python3",pid=123,fd=3))
        [::]:22
        127.0.0.1:8444 users:(("python3",pid=123,fd=3))
        """
        let p = ListeningPort.parse(out)
        #expect(p.map(\.port) == [22, 3027, 8444])
        #expect(p.first { $0.port == 8444 }?.process == "python3")
        #expect(p.first { $0.port == 8444 }?.isLoopback == true)
        #expect(p.first { $0.port == 3027 }?.isLoopback == false)
    }

    @Test func mountParsing() {
        let out = "/dev/disk3s1 on / (apfs)\nfuse-t:/x on /Users/a/DeskLink/dsk (nfs, nodev)\n"
        #expect(SSHFSArgs.isMounted(path: "/Users/a/DeskLink/dsk", mountOutput: out))
        #expect(!SSHFSArgs.isMounted(path: "/Users/a/DeskLink/ds", mountOutput: out))
    }

    @Test func terminalScriptQuotes() {
        let s = terminalScript(host: host, socket: "/a b/s", remoteCommand: ScreenCommands.open(name: "web"))
        #expect(s.contains("exec /usr/bin/ssh -o StrictHostKeyChecking=accept-new -S '/a b/s' -t 'devbox.example.com' "))
    }

    @Test func sanitizeDropsBadEntries() {
        let cfg = AppConfig(desktops: [
            Desktop(host: "good.example.com", label: "good"),
            Desktop(host: "-bad", label: "bad"),
            Desktop(host: "dup.example.com", label: "good"),
        ])
        #expect(cfg.sanitized().desktops.map(\.label) == ["good"])
    }
}

@Suite struct PortListTests {
    @Test func parsesListsAndRanges() throws {
        #expect(try PortList.parse("8080").get() == [8080])
        #expect(try PortList.parse("3000, 5173 8080-8082,3000").get() == [3000, 5173, 8080, 8081, 8082])
        #expect(try PortList.parse(" 22 ,\n443 ").get() == [22, 443])
    }

    @Test func rejectsBadInput() {
        for bad in ["", "abc", "80-", "-80", "9000-8000", "0", "70000", "1-1000", "1-3-5"] {
            if case .success = PortList.parse(bad) { Issue.record("accepted \(bad)") }
        }
        let many = (1...65).map { String(10000 + $0) }.joined(separator: ",")
        if case .success = PortList.parse(many) { Issue.record("accepted 65 ports") }
    }
}
