import Foundation

/// Runs system binaries with an explicit argument vector.
/// Never spawns a shell, never inherits the caller's PATH (CWE-78 / OWASP A03).
public enum Proc {
    public struct Result: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
        public var ok: Bool { status == 0 }
    }

    public enum Failure: Error, LocalizedError {
        case notAbsolute(String)
        case launch(String)
        case timedOut(String)

        public var errorDescription: String? {
            switch self {
            case .notAbsolute(let p): return "Refusing to run non-absolute executable path: \(p)"
            case .launch(let m): return "Could not launch process: \(m)"
            case .timedOut(let p): return "\(p) did not finish in time."
            }
        }
    }

    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private let cap: Int
        init(cap: Int) { self.cap = cap }
        func append(_ d: Data) {
            lock.lock(); defer { lock.unlock() }
            let room = cap - data.count
            if room > 0 { data.append(d.prefix(room)) }
        }
        var string: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }

    /// - Parameters:
    ///   - executable: absolute path to the binary (e.g. `/bin/launchctl`).
    ///   - args: argument vector, passed verbatim (no shell interpretation).
    ///   - timeout: hard deadline; the child is terminated when exceeded.
    ///   - maxOutput: bytes retained per stream (excess is drained and discarded).
    public static func run(_ executable: String, _ args: [String],
                           timeout: TimeInterval = 60,
                           maxOutput: Int = 4 << 20,
                           extraEnvironment: [String: String] = [:]) throws -> Result {
        guard executable.hasPrefix("/") else { throw Failure.notAbsolute(executable) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        p.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"].merging(extraEnvironment) { _, new in new }
        p.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let out = Sink(cap: maxOutput), err = Sink(cap: maxOutput)
        let group = DispatchGroup()
        for (pipe, sink) in [(outPipe, out), (errPipe, err)] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let h = pipe.fileHandleForReading
                while true {
                    let chunk = h.availableData
                    if chunk.isEmpty { break }
                    sink.append(chunk)
                }
                group.leave()
            }
        }

        let finished = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in finished.signal() }
        do { try p.run() } catch {
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            throw Failure.launch(error.localizedDescription)
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = finished.wait(timeout: .now() + 2)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            _ = group.wait(timeout: .now() + 2)
            throw Failure.timedOut((executable as NSString).lastPathComponent)
        }
        _ = group.wait(timeout: .now() + 5)
        return Result(status: p.terminationStatus, stdout: out.string, stderr: err.string)
    }
}
