import DeskLinkCore
import Foundation
import Observation

@MainActor
@Observable
final class TransferJob: Identifiable {
    enum State: Equatable {
        case running
        case done
        case failed(String)
        case cancelled
    }

    let id = UUID()
    let title: String
    let detail: String
    let started = Date()
    var bytes: Int64 = 0
    var total: Int64?
    var state: State = .running
    @ObservationIgnored var cancelHandler: (() -> Void)?

    init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var fraction: Double? {
        guard let t = total, t > 0 else { return nil }
        return min(1, Double(bytes) / Double(t))
    }

    func cancel() {
        guard state == .running else { return }
        cancelHandler?()
        state = .cancelled
    }
}

/// Streams a tar archive from one endpoint to another:
/// `producer (tar -c) → DeskLink (counts bytes) → consumer (tar -x)`.
/// No temporary copies and no local shell; both sides are argument-array processes.
final class TarPipe: @unchecked Sendable {
    private let producer = Process()
    private let consumer = Process()
    private let lock = NSLock()
    private var cancelled = false

    init(from: Endpoint, srcDir: String, names: [String], to: Endpoint, destDir: String) {
        Self.configure(producer, for: from, command: { RemoteFS.tarCreate(in: srcDir, names: names) },
                       localArgs: LocalTar.create(in: srcDir, names: names))
        Self.configure(consumer, for: to, command: { RemoteFS.tarExtract(into: destDir) },
                       localArgs: LocalTar.extract(into: destDir))
    }

    private static func configure(_ p: Process, for ep: Endpoint, command: () -> String, localArgs: [String]) {
        var env = ProcessRunner.environment
        env["COPYFILE_DISABLE"] = "1"   // no AppleDouble ._ files from bsdtar
        p.environment = env
        switch ep {
        case .mac:
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            p.arguments = localArgs
        case let .remote(host, socket):
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            p.arguments = SSHArgs.exec(command(), host: host, socket: socket)
        }
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        if producer.isRunning { producer.terminate() }
        if consumer.isRunning { consumer.terminate() }
    }

    /// Blocking. Returns nil on success, or an error message.
    func run(progress: @escaping (Int64) -> Void) -> String? {
        let fm = FileManager.default
        let errP = fm.temporaryDirectory.appendingPathComponent("desklink-\(UUID().uuidString).perr")
        let errC = fm.temporaryDirectory.appendingPathComponent("desklink-\(UUID().uuidString).cerr")
        fm.createFile(atPath: errP.path, contents: nil)
        fm.createFile(atPath: errC.path, contents: nil)
        defer { try? fm.removeItem(at: errP); try? fm.removeItem(at: errC) }

        let out = Pipe(), inp = Pipe()
        producer.standardInput = FileHandle.nullDevice
        producer.standardOutput = out
        producer.standardError = FileHandle(forWritingAtPath: errP.path)
        consumer.standardInput = inp
        consumer.standardOutput = FileHandle.nullDevice
        consumer.standardError = FileHandle(forWritingAtPath: errC.path)

        do {
            try consumer.run()
            try producer.run()
        } catch {
            cancel()
            return "Could not start transfer: \(error.localizedDescription)"
        }

        let reader = out.fileHandleForReading, writer = inp.fileHandleForWriting
        var total: Int64 = 0
        var lastReport = Date.distantPast
        var writeFailed = false
        while true {
            guard let chunk = try? reader.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            do { try writer.write(contentsOf: chunk) } catch { writeFailed = true; break }
            total += Int64(chunk.count)
            if Date().timeIntervalSince(lastReport) > 0.2 { lastReport = Date(); progress(total) }
        }
        try? writer.close()
        if writeFailed, producer.isRunning { producer.terminate() }
        producer.waitUntilExit()
        consumer.waitUntilExit()
        progress(total)

        lock.lock(); let wasCancelled = cancelled; lock.unlock()
        if wasCancelled { return "Cancelled" }
        if producer.terminationStatus == 0 && consumer.terminationStatus == 0 { return nil }
        let msg = [errC, errP].lazy
            .map { String(decoding: (try? Data(contentsOf: $0)) ?? Data(), as: UTF8.self) }
            .map { $0.split(separator: "\n").filter { !$0.hasPrefix("Warning: Permanently added") }.first.map(String.init) ?? "" }
            .first { !$0.isEmpty }
        return msg ?? "Transfer failed (exit \(producer.terminationStatus)/\(consumer.terminationStatus))"
    }
}
