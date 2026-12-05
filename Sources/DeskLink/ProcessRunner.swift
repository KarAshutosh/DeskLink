import Foundation

struct ProcResult {
    var status: Int32
    var out: String
    var err: String
    var timedOut = false

    var ok: Bool { status == 0 && !timedOut }

    /// Best single-line error message for the UI.
    var message: String {
        if timedOut { return "Timed out" }
        let text = (err.isEmpty ? out : err).trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = text.split(separator: "\n").map(String.init)
            .filter { !$0.hasPrefix("Warning: Permanently added") }
        return lines.last ?? "exit status \(status)"
    }
}

enum ProcessRunner {
    /// GUI apps get a minimal PATH; add the usual tool locations (Homebrew, FUSE-T's sshfs).
    static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let current = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        env["PATH"] = (current + extra.filter { !current.contains($0) }).joined(separator: ":")
        return env
    }()

    /// Runs an executable with an argument array (no shell). Output goes to temp files rather than
    /// pipes, so daemonizing children (sshfs) can never wedge the read.
    static func run(_ executable: String, _ args: [String], timeout: TimeInterval = 30,
                    extraEnv: [String: String] = [:]) async -> ProcResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: runBlocking(executable, args, timeout: timeout, extraEnv: extraEnv))
            }
        }
    }

    static func runBlocking(_ executable: String, _ args: [String], timeout: TimeInterval,
                            extraEnv: [String: String] = [:]) -> ProcResult {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        let outURL = tmp.appendingPathComponent("desklink-\(UUID().uuidString).out")
        let errURL = tmp.appendingPathComponent("desklink-\(UUID().uuidString).err")
        fm.createFile(atPath: outURL.path, contents: nil)
        fm.createFile(atPath: errURL.path, contents: nil)
        defer {
            try? fm.removeItem(at: outURL)
            try? fm.removeItem(at: errURL)
        }
        guard let outH = try? FileHandle(forWritingTo: outURL),
              let errH = try? FileHandle(forWritingTo: errURL) else {
            return ProcResult(status: -1, out: "", err: "could not create temp files")
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.environment = environment.merging(extraEnv) { _, new in new }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = outH
        p.standardError = errH

        do { try p.run() } catch {
            try? outH.close(); try? errH.close()
            return ProcResult(status: -1, out: "", err: "\(error.localizedDescription)")
        }

        var timedOut = false
        let killer = DispatchWorkItem {
            if p.isRunning { timedOut = true; p.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        p.waitUntilExit()
        killer.cancel()
        try? outH.close(); try? errH.close()

        let out = String(decoding: (try? Data(contentsOf: outURL)) ?? Data(), as: UTF8.self)
        let err = String(decoding: (try? Data(contentsOf: errURL)) ?? Data(), as: UTF8.self)
        return ProcResult(status: p.terminationStatus, out: out, err: err, timedOut: timedOut)
    }
}
