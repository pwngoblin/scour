import Foundation

public enum DiskSize {
    /// On-disk (allocated) size of a file or directory tree. Does not follow symlinks
    /// or cross into other volumes; hard links are counted once.
    public static func allocated(_ url: URL, cancelled: () -> Bool = { false }) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        if (st.st_mode & S_IFMT) != S_IFDIR { return Int64(st.st_blocks) * 512 }

        guard let root = strdup(url.path) else { return 0 }
        defer { free(root) }
        var argv: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let fts = fts_open(&argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return 0 }
        defer { fts_close(fts) }

        var total: Int64 = 0
        var seen = Set<HardLinkKey>()
        var n = 0
        while let ent = fts_read(fts) {
            n += 1
            if n & 0x3FF == 0, cancelled() { break }
            let info = Int32(ent.pointee.fts_info)
            switch info {
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT, FTS_D:
                guard let sp = ent.pointee.fts_statp else { continue }
                let s = sp.pointee
                if info == FTS_F, s.st_nlink > 1 {
                    let k = HardLinkKey(dev: s.st_dev, ino: s.st_ino)
                    if !seen.insert(k).inserted { continue }
                }
                total += Int64(s.st_blocks) * 512
            default:
                continue
            }
        }
        return total
    }

    struct HardLinkKey: Hashable { let dev: Int32; let ino: UInt64 }
}

public enum Fmt {
    public static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, b), countStyle: .file)
    }
}
