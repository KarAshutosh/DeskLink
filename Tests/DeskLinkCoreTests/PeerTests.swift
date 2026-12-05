import Foundation
import Testing
@testable import DeskLinkCore

@Suite struct PeerTests {
    let a = PeerSpec(alias: "devbox-2", host: "devbox-2.example.com", port: 22201,
                     keys: ["ssh-ed25519 AAAAC3Nza", "ecdsa-sha2-nistp256 AAAAE2Vj"])

    @Test func ports() {
        #expect(Peers.freePort(used: [22201, 22202]) == 22203)
    }

    @Test func keyLinesFromLookup() {
        let out = "# Host devbox found: line 3\n|1|abc=|def= ssh-ed25519 AAAAC3\ndevbox ecdsa-sha2-nistp256 AAAAE2 \n"
        #expect(Peers.keyLines(fromKnownHostsLookup: out) == ["ssh-ed25519 AAAAC3", "ecdsa-sha2-nistp256 AAAAE2"])
    }

    @Test func knownHostsNamesFollowSSHConfig() {
        // A ~/.ssh/config alias on a non-standard port: ssh files the key under [HostName]:Port.
        #expect(Peers.knownHostsNames(host: "box", sshConfig: "user dev\nhostname 10.0.0.5\nport 2222\n")
                == ["[10.0.0.5]:2222", "box"])
        // Port 22: the bare HostName.
        #expect(Peers.knownHostsNames(host: "box", sshConfig: "hostname box.example.com\nport 22\n")
                == ["box.example.com", "box"])
        // HostKeyAlias wins.
        #expect(Peers.knownHostsNames(host: "box", sshConfig: "hostname 10.0.0.5\nport 2222\nhostkeyalias boxkey\n")
                == ["boxkey", "box"])
        // A plain hostname, or ssh -G failing, still looks up the host itself, once.
        #expect(Peers.knownHostsNames(host: "devbox.example.com", sshConfig: "hostname devbox.example.com\nport 22\n")
                == ["devbox.example.com"])
        #expect(Peers.knownHostsNames(host: "box", sshConfig: "") == ["box"])
    }

    @Test func hostKeysFromDesktop() {
        let pubs = "ecdsa-sha2-nistp256 AAAAE2 root@box\nssh-ed25519 AAAAC3 root@box\nssh-rsa AAAAB3 root@box\n\ngarbage\n"
        let reported = Peers.keyLines(fromPublicKeys: pubs)
        #expect(reported == ["ecdsa-sha2-nistp256 AAAAE2", "ssh-ed25519 AAAAC3", "ssh-rsa AAAAB3"])
        // Known Ed25519 key confirmed by the desktop: its other keys are added.
        #expect(Peers.mergeHostKeys(known: ["ssh-ed25519 AAAAC3"], reported: reported)
                == ["ssh-ed25519 AAAAC3", "ecdsa-sha2-nistp256 AAAAE2", "ssh-rsa AAAAB3"])
        // A desktop whose keys don't include the known one adds nothing.
        #expect(Peers.mergeHostKeys(known: ["ssh-ed25519 OTHER"], reported: reported) == ["ssh-ed25519 OTHER"])
        #expect(Peers.mergeHostKeys(known: ["ssh-ed25519 AAAAC3"], reported: []) == ["ssh-ed25519 AAAAC3"])
    }

    @Test func configAndKnownHosts() {
        let block = Peers.sshConfigBlock([a])
        #expect(block.contains("Host devbox-2\n  HostName 127.0.0.1\n  Port 22201\n  HostKeyAlias devbox-2.example.com"))
        #expect(block.contains("StrictHostKeyChecking yes"))
        #expect(Peers.knownHosts([a]).hasPrefix("devbox-2.example.com ssh-ed25519 "))
        #expect(Peers.rcloneKnownHosts([a]).hasPrefix("[127.0.0.1]:22201 ssh-ed25519 "))
    }

    @Test func applyScriptBindsLoopbackAndMounts() {
        let s = Peers.applyScript([a])
        #expect(s.contains("host=127.0.0.1,port=22201"))
        #expect(s.contains("$HOME/desktops/devbox-2"))
        #expect(!s.contains("0.0.0.0"))
        #expect(!Peers.unmountAllScript.contains("rclone mount"))
    }

    @Test func parse() {
        let r = Peers.parseApply("mounted:a\nfailed:b:knownhosts: key mismatch\nremoved:c\nsshonly:d\n")
        #expect(r.mounted == ["a"])
        #expect(r.sshOnly == ["d"])
        #expect(r.failed == ["b": "knownhosts: key mismatch"])
    }

    @Test func peerForwardSpecs() {
        #expect(SSHArgs.peerLocalForward(port: 22201) == ["-L", "127.0.0.1:22201:localhost:22"])
        #expect(SSHArgs.peerRemoteForward(port: 22201) == ["-R", "127.0.0.1:22201:127.0.0.1:22201"])
    }

    @Test func applyScriptPicksKeyAndCleansUp() {
        let s = Peers.applyScript([PeerSpec(alias: "code-1", host: "code-1.example.com", port: 22202, keys: [])])
        // Picks the first usual key file, skips one whose certificate expired, and names that plainly.
        #expect(s.contains("for k in id_ed25519 id_ecdsa id_rsa; do"))
        #expect(s.contains("SSH certificate expired"))
        // The key check comes before the ssh-only fallback (no rclone/FUSE), so those desktops get it too.
        #expect(s.range(of: "SSH certificate expired")!.lowerBound < s.range(of: "sshonly:")!.lowerBound)
        // The certificate is only passed to rclone when there is one.
        #expect(s.contains("key_file=$key$pub,"))
        // A failed mount removes its empty folder and reports rclone's reason, not its connection string.
        #expect(s.contains("rmdir \"$m\" 2>/dev/null"))
        #expect(s.contains("s/.*NewFs: //"))
    }
}
