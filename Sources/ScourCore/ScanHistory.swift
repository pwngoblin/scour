import Foundation
import CryptoKit

/// Remembers the folder sizes of the last scan of each root so Space Lens can show what grew.
/// Stores relative paths and sizes only, in a private file (see `SecureJSON`).
public struct ScanSnapshot: Codable, Sendable {
    public var date: Date
    public var total: Int64
    public var sizes: [String: Int64]      // path relative to the root → bytes
}

public final class ScanHistory: @unchecked Sendable {
    static let maxFileSize = 512 << 10
    static let maxRoots = 8
    static let maxEntries = 400

    private struct File: Codable { var roots: [String: ScanSnapshot] = [:] }
    private let url: URL
    private let lock = NSLock()

    public static let shared = ScanHistory(url: SecureJSON.supportDirectory.appendingPathComponent("history.json"))
    public init(url: URL) { self.url = url }

    public func previous(for root: String) -> ScanSnapshot? {
        lock.lock(); defer { lock.unlock() }
        return SecureJSON.load(File.self, from: url, maxSize: Self.maxFileSize)?.roots[root]
    }

    /// Keeps the largest folders (depth ≤ 3) of `tree` as the new snapshot for its root.
    public func save(_ tree: FSNode, root: String, date: Date = Date()) {
        var sizes: [String: Int64] = [:]
        func walk(_ n: FSNode, rel: String, depth: Int) {
            for c in n.children where c.isDirectory {
                let p = rel.isEmpty ? c.name : rel + "/" + c.name
                sizes[p] = c.size
                if depth < 3 { walk(c, rel: p, depth: depth + 1) }
            }
        }
        walk(tree, rel: "", depth: 1)
        let top = sizes.sorted { $0.value > $1.value }.prefix(Self.maxEntries)
        let snap = ScanSnapshot(date: date, total: tree.size, sizes: Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.value) }))
        lock.lock(); defer { lock.unlock() }
        var f = SecureJSON.load(File.self, from: url, maxSize: Self.maxFileSize) ?? File()
        f.roots[root] = snap
        if f.roots.count > Self.maxRoots {
            for k in f.roots.sorted(by: { $0.value.date < $1.value.date }).prefix(f.roots.count - Self.maxRoots).map(\.key) { f.roots[k] = nil }
        }
        SecureJSON.save(f, to: url)
    }
}

public extension FSNode {
    /// Path relative to the scan root (matches `ScanSnapshot.sizes` keys).
    var relativePath: String {
        var parts: [String] = []
        var n: FSNode? = self
        while let x = n, x.parent != nil { parts.insert(x.name, at: 0); n = x.parent }
        return parts.joined(separator: "/")
    }
}
