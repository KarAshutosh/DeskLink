import Foundation

/// Desktop-to-desktop access routed through the Mac.
///
/// For a desktop X, the Mac holds `127.0.0.1:port(X) → X:22` (a local forward on X's control connection).
/// Every other connected desktop B gets `127.0.0.1:port(X) → Mac:127.0.0.1:port(X)` (a remote forward on
/// B's control connection). On B, `ssh <alias>` and `~/desktops/<alias>` then reach X's sshd with
/// B's own SSH key; the Mac only relays the encrypted SSH stream. Both listeners are loopback.
public struct PeerSpec: Hashable, Sendable {
    /// Name used on the desktops (ssh Host alias and ~/desktops/<alias>): the desktop's DeskLink label.
    public var alias: String
    /// The peer's real hostname (host-key alias, so its key is checked under its own name).
    public var host: String
    public var port: Int
    /// The peer's host-key lines (`<type> <base64>`), taken from the Mac's verified known_hosts.
    public var keys: [String]

    public init(alias: String, host: String, port: Int, keys: [String]) {
        self.alias = alias
        self.host = host
        self.port = port
        self.keys = keys
    }
}

public enum Peers {
    public static let portRange = 22201...22299

    /// Picks the lowest free port in `portRange` not in `used`.
    public static func freePort(used: Set<Int>) -> Int? {
        portRange.first { !used.contains($0) }
    }

    /// Names to look `host` up by in known_hosts, given `ssh -G host` output. ssh records a key under the
    /// resolved address (`HostName`, as `[name]:port` off port 22) or under `HostKeyAlias`, not under a
    /// `~/.ssh/config` alias, so `ssh-keygen -F <alias>` alone finds nothing for an aliased desktop.
    public static func knownHostsNames(host: String, sshConfig: String) -> [String] {
        var opts: [String: String] = [:]
        for line in sshConfig.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 1).map(String.init)
            if f.count == 2, opts[f[0]] == nil { opts[f[0]] = f[1].trimmingCharacters(in: .whitespaces) }
        }
        var names: [String] = []
        if let alias = opts["hostkeyalias"], !alias.isEmpty, alias != "none" { names.append(alias) }
        else if let name = opts["hostname"], !name.isEmpty {
            let port = opts["port"] ?? "22"
            names.append(port == "22" ? name : "[\(name)]:\(port)")
        }
        if !names.contains(host) { names.append(host) }
        return names
    }

    /// `<type> <key>` pairs from public key files (`<type> <key> [comment]` per line).
    public static func keyLines(fromPublicKeys output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ").map(String.init)
            guard f.count >= 2, f[0].hasPrefix("ssh-") || f[0].hasPrefix("ecdsa-") else { return nil }
            return "\(f[0]) \(f[1])"
        }
    }

    /// The known keys plus the desktop's own reported host keys, but only when the reported set includes a
    /// known key: that shows the reporting machine is the one known_hosts vouches for.
    public static func mergeHostKeys(known: [String], reported: [String]) -> [String] {
        guard reported.contains(where: known.contains) else { return known }
        return known + reported.filter { !known.contains($0) }
    }

    /// `<type> <key>` pairs from `ssh-keygen -F host` output (hashed or plain host field).
    public static func keyLines(fromKnownHostsLookup output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let f = line.split(separator: " ").map(String.init)
            guard f.count >= 3, f[1].hasPrefix("ssh-") || f[1].hasPrefix("ecdsa-") else { return nil }
            return "\(f[1]) \(f[2])"
        }
    }

    public static let blockStart = "# >>> DeskLink peers (managed by DeskLink; edits here are replaced) >>>"
    public static let blockEnd = "# <<< DeskLink peers <<<"

    public static func sshConfigBlock(_ peers: [PeerSpec]) -> String {
        var lines = [blockStart]
        for p in peers.sorted(by: { $0.alias < $1.alias }) {
            lines += [
                "Host \(p.alias)",
                "  HostName 127.0.0.1",
                "  Port \(p.port)",
                "  HostKeyAlias \(p.host)",
                "  UserKnownHostsFile ~/.desklink-peers/known_hosts",
                "  StrictHostKeyChecking yes",
                "  ServerAliveInterval 15",
            ]
        }
        lines.append(blockEnd)
        return lines.joined(separator: "\n")
    }

    /// known_hosts for ssh (keyed by the real hostname, used through HostKeyAlias).
    public static func knownHosts(_ peers: [PeerSpec]) -> String {
        peers.flatMap { p in p.keys.map { "\(p.host) \($0)" } }.joined(separator: "\n")
    }

    /// known_hosts for rclone, which checks the address it actually dials.
    public static func rcloneKnownHosts(_ peers: [PeerSpec]) -> String {
        peers.flatMap { p in p.keys.map { "[127.0.0.1]:\(p.port) \($0)" } }.joined(separator: "\n")
    }

    /// Bash script run on a desktop to make its peers match `peers` exactly: host keys, the managed
    /// ~/.ssh/config block, rclone and FUSE from the distribution's packages, mounts at
    /// ~/desktops/<alias>, and unmounting anything no longer present. Prints one `mounted:`/`failed:`
    /// line per peer.
    public static func applyScript(_ peers: [PeerSpec]) -> String {
        let names = peers.map(\.alias).map(shellQuote).joined(separator: " ")
        var s = """
        D="$HOME/.desklink-peers"; mkdir -p "$D" "$HOME/desktops"; chmod 700 "$D"
        printf '%s\\n' \(shellQuote(knownHosts(peers))) > "$D/known_hosts"
        printf '%s\\n' \(shellQuote(rcloneKnownHosts(peers))) > "$D/rclone_known_hosts"
        chmod 600 "$D/known_hosts" "$D/rclone_known_hosts"
        cfg="$HOME/.ssh/config"; mkdir -p "$HOME/.ssh"; touch "$cfg"; chmod 600 "$cfg"
        tmp="$(mktemp)"
        { printf '%s\\n\\n' \(shellQuote(sshConfigBlock(peers))); awk -v a=\(shellQuote(blockStart)) -v b=\(shellQuote(blockEnd)) '$0==a{skip=1;next} skip{if($0==b){skip=0;drop=1};next} drop&&$0==""{drop=0;next} {drop=0;print}' "$cfg"; } > "$tmp" && cat "$tmp" > "$cfg"; rm -f "$tmp"
        FM="$(command -v fusermount3 || command -v fusermount || true)"
        want=(\(names))
        # Unmount peers that are gone.
        for m in "$HOME"/desktops/*/; do
          [ -d "$m" ] || continue; n="$(basename "$m")"; keep=0
          for w in ${want[@]+"${want[@]}"}; do [ "$w" = "$n" ] && keep=1; done
          if [ "$keep" = 0 ]; then
            if mountpoint -q "$m" 2>/dev/null; then [ -n "$FM" ] && "$FM" -uz "$m" 2>/dev/null; fi
            rmdir "$m" 2>/dev/null; echo "removed:$n"
          fi
        done
        """
        guard !peers.isEmpty else { return s }
        let aliases = peers.map(\.alias).map(shellQuote).joined(separator: " ")
        s += """

        # The SSH key this desktop logs in to its peers with: the first of the usual key files that exists.
        # Its public key must be in each peer's ~/.ssh/authorized_keys. A certificate next to it
        # (<key>-cert.pub) is used too; an expired one is reported plainly instead of surfacing as an
        # authentication error from each peer.
        key=""; expired=""
        for k in id_ed25519 id_ecdsa id_rsa; do
          [ -f "$HOME/.ssh/$k" ] || continue
          c="$HOME/.ssh/$k-cert.pub"
          if [ -f "$c" ]; then
            to="$(ssh-keygen -L -f "$c" 2>/dev/null | awk '/Valid:/ {print $NF}')"; end="$(date -d "$to" +%s 2>/dev/null || echo 0)"
            [ "$to" = "forever" ] || [ "$end" -gt "$(date +%s)" ] || { expired="${expired:-$to}"; continue; }
          fi
          key="$HOME/.ssh/$k"; break
        done
        if [ -z "$key" ]; then
          if [ -n "$expired" ]; then echo "failed:all:this desktop's SSH certificate expired (${expired%T*})"
          else echo "failed:all:no SSH key on this desktop (~/.ssh/id_ed25519, id_ecdsa or id_rsa)"; fi
          exit 0
        fi
        pub=""; [ -f "$key-cert.pub" ] && pub=",pubkey_file=$key-cert.pub"
        # rclone and FUSE's helper from the distribution's packages.
        if ! command -v rclone >/dev/null 2>&1 || [ -z "$FM" ]; then
          if command -v apt-get >/dev/null 2>&1; then
            apt() { sudo -n DEBIAN_FRONTEND=noninteractive apt-get -y -qq -o DPkg::Lock::Timeout=120 "$@" >/dev/null 2>&1; }
            apt install rclone fuse3 || { for i in 1 2 3 4 5 6 7 8 9 10 11 12; do apt update && break; sleep 5; done; apt install rclone fuse3; }
          elif command -v dnf >/dev/null 2>&1; then sudo -n dnf -y -q install rclone fuse3 >/dev/null 2>&1
          elif command -v yum >/dev/null 2>&1; then sudo -n yum -y -q install rclone fuse >/dev/null 2>&1; fi
          FM="$(command -v fusermount3 || command -v fusermount || true)"
        fi
        # Without rclone (or FUSE) the peers are still reachable by name over ssh/scp.
        if ! command -v rclone >/dev/null 2>&1 || [ -z "$FM" ]; then
          for n in \(aliases); do m="$HOME/desktops/$n"; mountpoint -q "$m" 2>/dev/null || rmdir "$m" 2>/dev/null; echo "sshonly:$n"; done
          rmdir "$HOME/desktops" 2>/dev/null
          exit 0
        fi

        """
        for p in peers {
            let m = "$HOME/desktops/\(p.alias)"
            let remote = ":sftp,host=127.0.0.1,port=\(p.port),user=$USER,key_file=$key$pub,known_hosts_file=$D/rclone_known_hosts:"
            s += """
            m="\(m)"; mkdir -p "$m"
            if mountpoint -q "$m" 2>/dev/null && timeout 10 ls "$m" >/dev/null 2>&1; then echo "mounted:\(p.alias)"
            else
              mountpoint -q "$m" 2>/dev/null && [ -n "$FM" ] && "$FM" -uz "$m" 2>/dev/null
              rclone mount "\(remote)" "$m" --daemon --vfs-cache-mode writes --dir-cache-time 15s --contimeout 15s --timeout 60s --log-level NOTICE --log-file "$D/rclone-\(p.alias).log" </dev/null >/dev/null 2>&1
              if mountpoint -q "$m" 2>/dev/null; then echo "mounted:\(p.alias)"
              else
                # Don't leave an empty folder that looks like an empty desktop.
                rmdir "$m" 2>/dev/null
                why="$(grep -E 'CRITICAL|ERROR' "$D/rclone-\(p.alias).log" 2>/dev/null | tail -1 | sed 's/.*NewFs: //; s/.*couldn.t connect SSH: //' | cut -c1-160)"
                case "$why" in *"unable to authenticate"*) why="login refused by \(p.alias) (add this desktop's public key to its ~/.ssh/authorized_keys)" ;; esac
                echo "failed:\(p.alias):${why:-mount failed}"
              fi
            fi

            """
        }
        return s
    }

    /// Unmount every peer folder (used when DeskLink quits or linking is turned off).
    public static let unmountAllScript = applyScript([])

    public struct ApplyResult: Equatable, Sendable {
        public var mounted: [String] = []
        public var sshOnly: [String] = []
        public var failed: [String: String] = [:]
    }

    public static func parseApply(_ output: String) -> ApplyResult {
        var r = ApplyResult()
        for line in output.split(separator: "\n").map(String.init) {
            if line.hasPrefix("mounted:") { r.mounted.append(String(line.dropFirst(8))) }
            else if line.hasPrefix("sshonly:") { r.sshOnly.append(String(line.dropFirst(8))) }
            else if line.hasPrefix("failed:") {
                let rest = line.dropFirst(7)
                let name = rest.prefix { $0 != ":" }
                r.failed[String(name)] = String(rest.dropFirst(name.count + 1))
            }
        }
        return r
    }
}
