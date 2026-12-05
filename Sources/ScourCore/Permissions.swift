import Foundation

public enum Permissions {
    /// Full Disk Access probe: TCC-protected files are unreadable without it.
    public static var hasFullDiskAccess: Bool {
        let home = NSHomeDirectory()
        let probes = [home + "/Library/Application Support/com.apple.TCC/TCC.db",
                      home + "/Library/Safari/Bookmarks.plist",
                      "/Library/Application Support/com.apple.TCC/TCC.db"]
        var anyExists = false
        for p in probes {
            var st = stat()
            guard stat(p, &st) == 0 else { continue }
            anyExists = true
            let fd = open(p, O_RDONLY)
            if fd >= 0 { close(fd); return true }
        }
        if !anyExists {
            return (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Safari")) != nil
        }
        return false
    }

    public static let fullDiskAccessSettingsURL =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
}
