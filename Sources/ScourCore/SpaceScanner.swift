import Foundation

/// Size tree node. Small children are folded into an aggregate to keep memory bounded
/// even for a full-disk scan (millions of files → a few thousand nodes).
public final class FSNode: Identifiable, @unchecked Sendable {
    public let id = UUID()
    public let name: String
    public let isDirectory: Bool
    public internal(set) var size: Int64
    public internal(set) var children: [FSNode]
    public internal(set) weak var parent: FSNode?
    /// Bytes / item count of entries too small to keep individually.
    public internal(set) var otherSize: Int64 = 0
    public internal(set) var otherCount: Int = 0
    public internal(set) var fileCount: Int = 0

    init(name: String, isDirectory: Bool, size: Int64 = 0) {
        self.name = name; self.isDirectory = isDirectory; self.size = size; self.children = []
    }

    public var path: String {
        guard let p = parent else { return name }
        let pp = p.path
        return pp == "/" ? "/" + name : pp + "/" + name
    }
    public var url: URL { URL(fileURLWithPath: path) }

    /// Detaches this node after its file was removed and propagates the size change upward.
    public func removeFromParent() {
        guard let p = parent else { return }
        p.children.removeAll { $0 === self }
        var a: FSNode? = p
        while let n = a { n.size -= size; n.fileCount -= fileCount; a = n.parent }
        parent = nil
    }
}

public final class SpaceScanner: @unchecked Sendable {
    public struct Stats: Sendable { public var items = 0; public var unreadable = 0 }
    public typealias Progress = @Sendable (_ items: Int, _ bytes: Int64, _ current: String) -> Void

    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    /// Paths skipped when scanning "/" (they are other volumes or firmlinked duplicates).
    public static let rootSkips: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/net", "/home"]

    static func name(_ ent: UnsafeMutablePointer<FTSENT>) -> String {
        let full = String(cString: ent.pointee.fts_path)
        return (full as NSString).lastPathComponent
    }

    /// - Parameter minItemSize: entries smaller than this are aggregated into "other".
    public func scan(root: URL, minItemSize: Int64, progress: Progress) -> (FSNode, Stats) {
        let rootPath = root.standardizedFileURL.path
        let rootNode = FSNode(name: rootPath, isDirectory: true)
        var stats = Stats()
        guard let r = strdup(rootPath) else { return (rootNode, stats) }
        defer { free(r) }
        var argv: [UnsafeMutablePointer<CChar>?] = [r, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            return (rootNode, stats)
        }
        defer { fts_close(fts) }

        var stack: [FSNode] = []
        var seenLinks = Set<DiskSize.HardLinkKey>()
        var total: Int64 = 0
        var lastReport = Date()

        func attach(_ child: FSNode, to parent: FSNode) {
            parent.size += child.size
            parent.fileCount += child.fileCount
            if child.size >= minItemSize {
                child.parent = parent
                parent.children.append(child)
            } else {
                parent.otherSize += child.size
                parent.otherCount += max(1, child.fileCount)
            }
        }

        while let ent = fts_read(fts) {
            let info = Int32(ent.pointee.fts_info)
            let level = Int(ent.pointee.fts_level)
            stats.items += 1
            if stats.items & 0xFFF == 0 {
                if isCancelled { break }
                if Date().timeIntervalSince(lastReport) > 0.15 {
                    lastReport = Date()
                    progress(stats.items, total, String(cString: ent.pointee.fts_path))
                }
            }
            switch info {
            case FTS_D:
                let path = String(cString: ent.pointee.fts_path)
                if level > 0 && rootPath == "/" && Self.rootSkips.contains(path) {
                    fts_set(fts, ent, FTS_SKIP); continue
                }
                if level > 0, path.hasPrefix("/Volumes/") && !rootPath.hasPrefix("/Volumes/") {
                    fts_set(fts, ent, FTS_SKIP); continue
                }
                let node = level == 0 ? rootNode
                    : FSNode(name: Self.name(ent), isDirectory: true)
                if let sp = ent.pointee.fts_statp {
                    let b = Int64(sp.pointee.st_blocks) * 512
                    node.size += b; total += b
                }
                stack.append(node)
            case FTS_DP:
                guard let node = stack.popLast() else { continue }
                node.children.sort { $0.size > $1.size }
                if let parent = stack.last { attach(node, to: parent) }
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let parent = stack.last, let sp = ent.pointee.fts_statp else { continue }
                let s = sp.pointee
                if s.st_nlink > 1 && info == FTS_F {
                    if !seenLinks.insert(.init(dev: s.st_dev, ino: s.st_ino)).inserted { continue }
                }
                let b = Int64(s.st_blocks) * 512
                total += b
                let f = FSNode(name: Self.name(ent), isDirectory: false, size: b)
                f.fileCount = 1
                attach(f, to: parent)
            case FTS_DNR:
                // An unreadable directory is reported as FTS_DNR *instead of* FTS_DP after its
                // FTS_D, so its node must be popped here or every later sibling nests under it.
                stats.unreadable += 1
                if stack.count == level + 1, let node = stack.popLast() {
                    if let parent = stack.last { attach(node, to: parent) }
                }
            case FTS_ERR, FTS_NS:
                stats.unreadable += 1
            default:
                continue
            }
        }
        // Unwind if cancelled mid-tree.
        while let node = stack.popLast() {
            node.children.sort { $0.size > $1.size }
            if let parent = stack.last { attach(node, to: parent) }
        }
        return (rootNode, stats)
    }
}

