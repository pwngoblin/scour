import Foundation

/// Central guard for every destructive file operation.
/// Deny-by-default for system roots and well-known container folders (CWE-22, OWASP A01).
public enum SafePath {
    public static var home: String {
        canonicalize(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    }

    /// Canonical path of `url` WITHOUT following a symlink in the final component
    /// (we want to remove the link itself, never its target).
    public static func canonicalize(_ url: URL) -> String {
        let std = url.standardizedFileURL
        let last = std.lastPathComponent
        let parent = std.deletingLastPathComponent()
        if std.path == "/" { return "/" }
        var parentPath = parent.resolvingSymlinksInPath().path
        // `/private/var` & co: resolvingSymlinksInPath strips "/private"; restore canonical form.
        for p in ["/var", "/tmp", "/etc"] where parentPath == p || parentPath.hasPrefix(p + "/") {
            parentPath = "/private" + parentPath
        }
        return parentPath == "/" ? "/" + last : parentPath + "/" + last
    }

    /// Exact paths that must never be removed.
    static func protectedExact(home h: String) -> Set<String> {
        var s: Set<String> = [
            "/", "/System", "/Library", "/Applications", "/Users", "/Users/Shared", "/usr", "/bin",
            "/sbin", "/private", "/private/etc", "/private/var", "/private/tmp", "/opt", "/cores",
            "/Volumes", "/dev", "/usr/local", "/opt/homebrew",
            "/Applications/Utilities", "/private/var/db", "/private/var/db/receipts",
            h, h + "/Library", h + "/Desktop", h + "/Documents", h + "/Downloads", h + "/Pictures",
            h + "/Movies", h + "/Music", h + "/Public", h + "/Applications"
        ]
        for lib in ["/Library", h + "/Library"] {
            for sub in LibraryLocations.standardSubfolders {
                s.insert(lib + "/" + sub)
            }
        }
        return s
    }

    /// Prefixes under which nothing may be removed.
    static let protectedPrefixes: [String] = [
        "/System/", "/bin/", "/sbin/", "/usr/bin/", "/usr/sbin/", "/usr/lib/", "/usr/libexec/",
        "/usr/share/", "/usr/standalone/", "/private/etc/", "/dev/", "/Library/Apple/",
        "/private/var/db/", "/private/var/root/", "/private/var/vm/",
        "/Library/Application Support/com.apple.TCC/"
    ]

    /// Prefixes carved out of `protectedPrefixes`.
    static let allowedUnderProtected: [String] = [
        "/private/var/db/receipts/"
    ]

    public enum Verdict: Equatable, Sendable {
        case allowed
        case denied(String)
    }

    public static func check(_ url: URL, home h: String = SafePath.home) -> Verdict {
        guard url.isFileURL else { return .denied("Not a file URL") }
        let path = canonicalize(url)
        guard path.hasPrefix("/"), !path.contains("/../"), !path.hasSuffix("/..") else {
            return .denied("Non-canonical path")
        }
        if protectedExact(home: h).contains(path) { return .denied("Protected system location") }
        let withSlash = path + "/"
        if allowedUnderProtected.contains(where: { withSlash.hasPrefix($0) && withSlash != $0 }) {
            return .allowed
        }
        if protectedPrefixes.contains(where: { withSlash.hasPrefix($0) }) {
            return .denied("Inside a protected system location")
        }
        // Only allow removal inside the user's home, /Applications, /Library, /Users/Shared,
        // /private/tmp, /private/var/folders and /usr/local, /opt — everything else is denied.
        let roots = [h + "/", "/Applications/", "/Library/", "/Users/Shared/", "/private/tmp/",
                     "/private/var/folders/", "/private/var/db/receipts/", "/usr/local/", "/opt/"]
        guard roots.contains(where: { path.hasPrefix($0) }) else {
            return .denied("Outside of removable locations")
        }
        return .allowed
    }

    public static func isRemovable(_ url: URL) -> Bool { check(url) == .allowed }
}
