import Foundation
import os

public struct VolumeSpace: Sendable {
    public let total: Int64
    public let available: Int64          // truly free now
    public let availableImportant: Int64 // free + what macOS can purge on demand
    public var purgeable: Int64 { max(0, availableImportant - available) }
    public var used: Int64 { total - available }
}

public enum Purgeable {
    static let log = Logger(subsystem: "com.local.scour", category: "purgeable")

    public static func space(of url: URL = URL(fileURLWithPath: NSHomeDirectory())) -> VolumeSpace? {
        var u = url
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                      .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity else { return nil }
        let free = rawFree(url.path) ?? Int64(v.volumeAvailableCapacity ?? 0)
        return VolumeSpace(total: Int64(total), available: free,
                           availableImportant: max(free, v.volumeAvailableCapacityForImportantUsage ?? 0))
    }

    /// statfs free space — never cached.
    public static func rawFree(_ path: String) -> Int64? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        return Int64(s.f_bavail) * Int64(s.f_bsize)
    }

    // MARK: Local Time Machine snapshots

    /// Snapshot dates look like `2026-11-14-101500`.
    public static func isValidSnapshotDate(_ s: String) -> Bool {
        s.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil
    }

    public static func parseSnapshots(_ output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("com.apple.TimeMachine.") else { return nil }
            var d = l.dropFirst("com.apple.TimeMachine.".count)
            if d.hasSuffix(".local") { d = d.dropLast(6) }
            let date = String(d)
            return isValidSnapshotDate(date) ? date : nil
        }
    }

    public static func localSnapshots() -> [String] {
        guard let r = try? Proc.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 30), r.ok else { return [] }
        return parseSnapshots(r.stdout)
    }

    /// Returns nil on success or a human-readable error.
    public static func deleteSnapshot(_ date: String) -> String? {
        guard isValidSnapshotDate(date) else { return "Invalid snapshot identifier" }
        do {
            let r = try Proc.run("/usr/bin/tmutil", ["deletelocalsnapshots", date], timeout: 120)
            if r.ok { return nil }
            let msg = (r.stderr.isEmpty ? r.stdout : r.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
            return msg.isEmpty ? "tmutil exited with status \(r.status)" : msg
        } catch { return error.localizedDescription }
    }

    /// Asks CacheDelete (via tmutil) to purge up to `bytes` at the highest urgency.
    public static func thin(bytes: Int64) -> String? {
        do {
            let r = try Proc.run("/usr/bin/tmutil", ["thinlocalsnapshots", "/", String(max(0, bytes)), "4"], timeout: 300)
            return r.ok ? nil : (r.stderr.isEmpty ? r.stdout : r.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        } catch { return error.localizedDescription }
    }

    // MARK: Pressure purge

    public static var balloonURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/com.local.scour/purge.balloon")
    }

    /// Removes a balloon file left behind by a crash.
    public static func cleanupStaleBalloon() {
        let p = balloonURL.path
        var st = stat()
        if lstat(p, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG { unlink(p) }
    }

    public struct PurgeResult: Sendable {
        public let freedBefore: Int64
        public let freedAfter: Int64
        public let message: String
    }

    public final class Balloon: @unchecked Sendable {
        private let lock = NSLock()
        private var stop = false
        public init() {}
        public func cancel() { lock.lock(); stop = true; lock.unlock() }
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stop }

        /// Temporarily fills the volume so macOS evicts purgeable data, then deletes the file.
        /// Free space never drops below `floor`; the balloon is always removed (defer + launch cleanup).
        public func run(floor: Int64, timeLimit: TimeInterval = 900,
                        progress: @Sendable (_ written: Int64, _ purgeableLeft: Int64) -> Void) -> PurgeResult {
            let path = balloonURL.path
            let before = space()?.available ?? 0
            try? FileManager.default.createDirectory(at: balloonURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            cleanupStaleBalloon()
            let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else {
                return PurgeResult(freedBefore: before, freedAfter: before, message: "Could not create temporary file (errno \(errno)).")
            }
            _ = fcntl(fd, F_NOCACHE, 1)
            let (written, reason) = fill(fd: fd, path: path, floor: floor, timeLimit: timeLimit, progress: progress)
            ftruncate(fd, 0)
            close(fd)
            unlink(path)
            log.info("Balloon purge ended: \(reason, privacy: .public), wrote \(written) bytes")
            // Give APFS a moment to reclaim the freed blocks.
            usleep(1_500_000)
            let after = space()?.available ?? before
            return PurgeResult(freedBefore: before, freedAfter: after, message: reason)
        }

        private func fill(fd: Int32, path: String, floor: Int64, timeLimit: TimeInterval,
                          progress: @Sendable (Int64, Int64) -> Void) -> (Int64, String) {
            let chunk = 64 << 20
            let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
            defer { buf.deallocate() }
            // Non-zero pattern so APFS can't treat it as sparse.
            memset(buf, 0xA5, chunk)
            var written: Int64 = 0
            var starvedSince: Date?
            let start = Date()
            while true {
                if cancelled { return (written, "Stopped") }
                if Date().timeIntervalSince(start) > timeLimit { return (written, "Time limit reached") }
                guard let sp = space() else { return (written, "Could not read volume state") }
                progress(written, sp.purgeable)
                if sp.purgeable < (256 << 20) { return (written, "Purgeable space released") }
                let free = rawFree(path) ?? 0
                if free - Int64(chunk) < floor {
                    // Wait for macOS to purge; give up if it doesn't within 20s.
                    let since = starvedSince ?? Date()
                    starvedSince = since
                    if Date().timeIntervalSince(since) > 20 { return (written, "macOS released all it would") }
                    usleep(500_000); continue
                }
                starvedSince = nil
                let n = write(fd, buf, chunk)
                if n <= 0 { return (written, errno == ENOSPC ? "Disk full guard" : "Write error \(errno)") }
                written += Int64(n)
            }
        }
    }
}
