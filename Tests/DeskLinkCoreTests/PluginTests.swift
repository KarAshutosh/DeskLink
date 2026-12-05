import Foundation
import Testing
@testable import DeskLinkCore

@Suite struct PluginTests {
    @Test func parsesHeaders() {
        let text = """
        #!/bin/bash
        # @name     Desktop health
        # @icon     gauge
        # @about    Load and disk
        # @target   desktop
        # @refresh  60
        # @button   Top | run | ps aux | head
        # @button   Shell | terminal | bash -l
        # @button   Nuke | run,confirm | rm -rf ~/tmp/x
        echo hi
        """
        let m = PluginManifest.parse(text, fallbackName: "x")
        #expect(m.name == "Desktop health")
        #expect(m.icon == "gauge")
        #expect(m.target == .desktop)
        #expect(m.refresh == 60)
        #expect(m.display)
        #expect(m.shell == "bash")
        #expect(m.buttons.map(\.label) == ["Top", "Shell", "Nuke"])
        #expect(m.buttons[0].command == "ps aux | head")      // pipes in the command survive
        #expect(m.buttons[1].terminal && !m.buttons[1].confirm)
        #expect(m.buttons[2].confirm && !m.buttons[2].terminal)
        #expect(m.warnings.isEmpty)
    }

    @Test func defaultsAndWarnings() {
        let m = PluginManifest.parse("echo hi\n# @display no\n# @target moon\n# @button broken\n# @bogus 1\n", fallbackName: "thing")
        #expect(m.name == "thing")
        #expect(m.target == .mac)
        #expect(m.shell == "zsh")
        #expect(!m.display)
        #expect(m.buttons.isEmpty)
        #expect(m.warnings.count == 3)
    }

    @Test func macFlagButtons() {
        let m = PluginManifest.parse("""
        # @target desktop
        # @button Copy here | terminal,mac | "${DESKLINK_SCRIPTS:?x}/dlcp" --list
        # @button Watch | terminal | screen -x desktop-setup 2>/dev/null || echo none
        """, fallbackName: "x")
        #expect(m.warnings.isEmpty)
        #expect(m.buttons[0].onMac && m.buttons[0].terminal)
        #expect(!m.buttons[1].onMac)
        #expect(m.buttons[1].command == "screen -x desktop-setup 2>/dev/null || echo none")
    }

    @Test func ansiStripped() {
        #expect(stripANSI("\u{1B}[1;31mred\u{1B}[0m plain") == "red plain")
    }

    @Test func remoteCommandQuotesScript() {
        let c = remoteScriptCommand("echo 'a' && echo $HOME", shell: "bash", env: ["DESKLINK_LABEL": "it's"])
        #expect(c == #"export DESKLINK_LABEL='it'\''s'; bash -c 'echo '\''a'\'' && echo $HOME'"#)
        #expect(remoteScriptCommand("x", shell: "zsh", env: [:]).hasPrefix("$(command -v zsh || command -v bash) -c "))
    }
}
