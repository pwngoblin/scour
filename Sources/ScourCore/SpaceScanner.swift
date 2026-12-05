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
    /// Last modification time (seconds since 1970); 0 when unknown.
    public internal(set) var modified: Int64 = 0
    public var kind: FileKind { isDirectory ? .other : FileKind.of(name: name) }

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

/// Parallel directory scanner built on `getattrlistbulk(2)`: one syscall returns name, type,
/// link count and allocated size for a whole batch of entries (no per-file `stat`), and
/// directories are listed concurrently. Files below `minItemSize` are folded into their
/// parent's "other" bucket as they are read, so memory stays bounded on a full-disk scan.
public final class SpaceScanner: @unchecked Sendable {
    public struct Stats: Sendable { public var items = 0; public var unreadable = 0 }
    public typealias Progress = @Sendable (_ items: Int, _ bytes: Int64, _ current: String) -> Void

    /// Paths skipped when scanning "/" (they are other volumes or firmlinked duplicates).
    public static let rootSkips: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/net", "/home"]

    /// Mount points of every other volume (Data firmlink target, cryptex/simulator images, /Volumes/*, autofs).
    /// They are skipped so nothing is counted twice or from another disk.
    static func mountPoints() -> Set<String> {
        var out = Set<String>()
        var ptr: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&ptr, MNT_NOWAIT)
        guard n > 0, let ptr else { return out }
        for i in 0..<Int(n) {
            var fs = ptr[i]
            let path = withUnsafePointer(to: &fs.f_mntonname) {
                String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            }
            if path != "/" { out.insert(path) }
        }
        return out
    }

    private var skipPaths: Set<String> = []
    private var scanRoot = ""
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    // MARK: Per-directory state

    private final class Dir {
        let node: FSNode
        let path: String
        let up: Dir?
        let lock = NSLock()
        var pending = 1                 // 1 = own listing still running
        var done: [FSNode] = []         // finished sub-directories
        var ownBytes: Int64 = 0         // bytes of this directory's direct files (kept + folded)
        var fileCount = 0
        var otherBytes: Int64 = 0
        var otherCount = 0
        init(node: FSNode, path: String, up: Dir?) { self.node = node; self.path = path; self.up = up }
    }

    // MARK: Shared scan state

    private let shared = NSLock()
    private var items = 0
    private var bytes: Int64 = 0
    private var unreadable = 0
    private var links = Set<UInt64>()
    private var lastReport = Date.distantPast

    private func isNewLink(_ id: UInt64) -> Bool { shared.lock(); defer { shared.unlock() }; return links.insert(id).inserted }

    private func report(items n: Int, bytes b: Int64, path: String, progress: Progress) {
        shared.lock()
        items += n; bytes += b
        let now = Date()
        let due = now.timeIntervalSince(lastReport) > 0.15
        if due { lastReport = now }
        let (i, by) = (items, bytes)
        shared.unlock()
        if due { progress(i, by, path) }
    }

    // MARK: Scan

    /// - Parameter minItemSize: entries smaller than this are aggregated into "other".
    public func scan(root: URL, minItemSize: Int64, progress: @escaping Progress) -> (FSNode, Stats) {
        let rootPath = root.standardizedFileURL.path
        scanRoot = rootPath
        skipPaths = Self.mountPoints().subtracting([rootPath])
        if rootPath == "/" { skipPaths.formUnion(Self.rootSkips) }
        let rootNode = FSNode(name: rootPath, isDirectory: true)
        let finished = DispatchSemaphore(value: 0)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = max(4, ProcessInfo.processInfo.activeProcessorCount)
        queue.qualityOfService = .userInitiated

        let rootDir = Dir(node: rootNode, path: rootPath, up: nil)
        func spawn(_ d: Dir) {
            queue.addOperation { [self] in
                list(d, minItemSize: minItemSize, spawn: spawn, progress: progress)
                complete(d, minItemSize: minItemSize, finished: finished)
            }
        }
        spawn(rootDir)
        finished.wait()
        queue.waitUntilAllOperationsAreFinished()
        shared.lock(); defer { shared.unlock() }
        return (rootNode, Stats(items: items, unreadable: unreadable))
    }

    /// Lists one directory and spawns a task per sub-directory.
    private func list(_ d: Dir, minItemSize: Int64, spawn: (Dir) -> Void, progress: Progress) {
        if isCancelled { return }
        let fd = open(d.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { shared.lock(); unreadable += 1; shared.unlock(); return }
        defer { close(fd) }

        var al = attrlist()
        al.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        al.commonattr = 0x8000_0000 /* RETURNED_ATTRS */ | 0x1 /* NAME */ | 0x8 /* OBJTYPE */ | 0x400 /* MODTIME */ | 0x0200_0000 /* FILEID */
        al.fileattr = 0x1 /* LINKCOUNT */ | 0x4 /* ALLOCSIZE */
        let cap = 256 << 10
        let buf = UnsafeMutableRawPointer.allocate(byteCount: cap, alignment: 16)
        defer { buf.deallocate() }

        var batchItems = 0
        var batchBytes: Int64 = 0
        var subdirs: [Dir] = []

        while true {
            let n = getattrlistbulk(fd, &al, buf, cap, UInt64(FSOPT_PACK_INVAL_ATTRS))
            if n < 0 { shared.lock(); unreadable += 1; shared.unlock(); break }
            if n == 0 { break }
            var p = UnsafeRawPointer(buf)
            for _ in 0..<Int(n) {
                let start = p
                let len = Int(p.loadUnaligned(as: UInt32.self))
                var q = p + 4
                let ret = q.loadUnaligned(as: attribute_set_t.self); q += MemoryLayout<attribute_set_t>.size
                defer { p = start + len }
                guard ret.commonattr & 0x1 != 0 else { continue }
                let ref = q.loadUnaligned(as: attrreference_t.self)
                let name = String(cString: (q + Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                q += MemoryLayout<attrreference_t>.size
                var type: UInt32 = 0
                if ret.commonattr & 0x8 != 0 { type = q.loadUnaligned(as: UInt32.self); q += 4 }
                var mtime: Int64 = 0
                if ret.commonattr & 0x400 != 0 { mtime = Int64(q.loadUnaligned(as: Int.self)); q += MemoryLayout<timespec>.size }
                var fileID: UInt64 = 0
                if ret.commonattr & 0x0200_0000 != 0 { fileID = q.loadUnaligned(as: UInt64.self); q += 8 }
                var nlink: UInt32 = 1
                if ret.fileattr & 0x1 != 0 { nlink = q.loadUnaligned(as: UInt32.self); q += 4 }
                var alloc: Int64 = 0
                if ret.fileattr & 0x4 != 0 { alloc = q.loadUnaligned(as: Int64.self); q += 8 }
                batchItems += 1

                let childPath = d.path == "/" ? "/" + name : d.path + "/" + name
                if type == 2 /* VDIR */ {
                    if skipPaths.contains(childPath) { continue }
                    let node = FSNode(name: name, isDirectory: true)
                    node.parent = d.node
                    node.modified = mtime
                    let sub = Dir(node: node, path: childPath, up: d)
                    subdirs.append(sub)
                    continue
                }
                // File, symlink or other leaf. Count a hard-linked file only once.
                if nlink > 1 && type == 1 && fileID != 0 && !isNewLink(fileID) { continue }
                batchBytes += alloc
                d.fileCount += 1
                d.ownBytes += alloc
                if alloc >= minItemSize {
                    let f = FSNode(name: name, isDirectory: false, size: alloc)
                    f.modified = mtime
                    f.fileCount = 1
                    f.parent = d.node
                    d.node.children.append(f)
                } else {
                    d.otherBytes += alloc; d.otherCount += 1
                }
            }
            if batchItems > 2000 {
                report(items: batchItems, bytes: batchBytes, path: d.path, progress: progress)
                batchItems = 0; batchBytes = 0
            }
        }
        report(items: batchItems, bytes: batchBytes, path: d.path, progress: progress)
        if !subdirs.isEmpty {
            d.lock.lock(); d.pending += subdirs.count; d.lock.unlock()
            for s in subdirs { spawn(s) }
        }
    }

    /// Called when a directory's own listing is done; finalises it once all sub-directories are too.
    private func complete(_ d: Dir, minItemSize: Int64, finished: DispatchSemaphore) {
        var cur: Dir? = d
        while let dir = cur {
            dir.lock.lock()
            dir.pending -= 1
            let ready = dir.pending == 0
            dir.lock.unlock()
            guard ready else { return }
            // All sub-directories are final: fold, sort and size this node.
            let node = dir.node
            var size = dir.ownBytes
            var files = dir.fileCount
            var otherBytes = dir.otherBytes, otherCount = dir.otherCount
            for sub in dir.done {
                size += sub.size; files += sub.fileCount
                if sub.size >= minItemSize { node.children.append(sub) }
                else { otherBytes += sub.size; otherCount += max(1, sub.fileCount) }
            }
            node.size = size; node.fileCount = files
            node.otherSize = otherBytes; node.otherCount = otherCount
            node.children.sort { $0.size > $1.size }
            guard let up = dir.up else { finished.signal(); return }
            up.lock.lock(); up.done.append(node); up.lock.unlock()
            cur = up
        }
    }
}
