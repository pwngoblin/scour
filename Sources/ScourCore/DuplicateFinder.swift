import Foundation
import CryptoKit

public struct DuplicateGroup: Identifiable, Sendable {
    public let id = UUID()
    public let size: Int64
    public let urls: [URL]                 // identical content, oldest first
    public var wasted: Int64 { size * Int64(urls.count - 1) }
    public init(size: Int64, urls: [URL]) { self.size = size; self.urls = urls }
}

/// Finds byte-identical files: group by size → hash the first 64 KB → hash the whole file (SHA-256).
public enum DuplicateFinder {
    public static func find(_ files: [(url: URL, size: Int64)], minSize: Int64 = 1 << 20,
                            cancelled: () -> Bool = { false }) -> [DuplicateGroup] {
        var bySize: [Int64: [URL]] = [:]
        for f in files where f.size >= minSize { bySize[f.size, default: []].append(f.url) }
        var out: [DuplicateGroup] = []
        for (size, urls) in bySize where urls.count > 1 {
            if cancelled() { break }
            var byHead: [Data: [URL]] = [:]
            for u in urls { if let h = hash(u, limit: 64 << 10) { byHead[h, default: []].append(u) } }
            for (_, same) in byHead where same.count > 1 {
                var byFull: [Data: [URL]] = [:]
                for u in same {
                    if cancelled() { return out }
                    if let h = hash(u, limit: nil) { byFull[h, default: []].append(u) }
                }
                for (_, dup) in byFull where dup.count > 1 {
                    let sorted = dup.sorted { mtime($0) < mtime($1) }
                    out.append(DuplicateGroup(size: size, urls: sorted))
                }
            }
        }
        return out.sorted { $0.wasted > $1.wasted }
    }

    static func mtime(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture }

    static func hash(_ url: URL, limit: Int?) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var left = limit ?? Int.max
        while left > 0 {
            guard let chunk = try? h.read(upToCount: min(1 << 20, left)), !chunk.isEmpty else { break }
            hasher.update(data: chunk); left -= chunk.count
        }
        return Data(hasher.finalize())
    }
}
