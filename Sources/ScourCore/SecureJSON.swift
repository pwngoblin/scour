import Foundation

/// Small private JSON files in Scour's Application Support folder.
/// Directory 0700, file 0600, atomic write (create-exclusive temp + rename). Reads refuse symlinks,
/// files owned by another user, non-regular files and anything over `maxSize`.
public enum SecureJSON {
    public static func load<T: Decodable>(_ type: T.Type, from url: URL, maxSize: Int) -> T? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == getuid(), Int(st.st_size) <= maxSize,
              let raw = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: raw)
    }

    @discardableResult
    public static func save<T: Encodable>(_ value: T, to url: URL) -> Bool {
        let dir = url.deletingLastPathComponent()
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])) != nil else { return false }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        guard let bytes = try? enc.encode(value) else { return false }
        let tmp = dir.appendingPathComponent(".tmp-\(UUID().uuidString)").path
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let ok = bytes.withUnsafeBytes { write(fd, $0.baseAddress, bytes.count) } == bytes.count
        close(fd)
        return ok && rename(tmp, url.path) == 0
    }

    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scour", isDirectory: true)
    }
}
