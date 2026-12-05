import Foundation

/// Decides which Library entries belong to which app.
public enum Matcher {
    public enum Confidence: Int, Sendable, Comparable {
        case low = 0, medium = 1, high = 2
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// True for `com.vendor.product`-style identifiers (≥ 3 components).
    public static func looksLikeBundleID(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, s.count <= 255 else { return false }
        for p in parts {
            guard !p.isEmpty, p.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return false }
        }
        return parts[0].first?.isLetter == true
    }

    /// Strips Group Container / ByHost decorations and returns an identifier-ish key.
    public static func normalizedIdentifier(_ key: String) -> String {
        var k = key
        if k.hasPrefix("group.") { k = String(k.dropFirst(6)) }
        // Team-ID prefix: 10 uppercase alphanumerics, e.g. "UBF8T346G9.com.vendor.app"
        let parts = k.split(separator: ".", maxSplits: 1)
        if parts.count == 2, parts[0].count == 10, parts[0].allSatisfy({ $0.isUppercase || $0.isNumber }) {
            k = String(parts[1])
            if k.hasPrefix("group.") { k = String(k.dropFirst(6)) }
        }
        // ByHost: "com.vendor.app.XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX" or 12-hex host suffix.
        if let dot = k.lastIndex(of: ".") {
            let tail = k[k.index(after: dot)...]
            let hex = tail.allSatisfy { $0.isHexDigit || $0 == "-" }
            if hex && (tail.count == 36 || tail.count == 12) { k = String(k[..<dot]) }
        }
        return k
    }

    /// `id` equals `bundleID` or is a sub-identifier of it (`com.x.app.helper`).
    public static func identifier(_ id: String, belongsTo bundleID: String) -> Bool {
        let a = id.lowercased(), b = bundleID.lowercased()
        return a == b || a.hasPrefix(b + ".")
    }

    /// Picks the installed bundle ID that most specifically owns `id` (longest prefix wins),
    /// so `com.google.Chrome.canary` is never attributed to `com.google.Chrome`.
    public static func owner(of id: String, among bundleIDs: [String]) -> String? {
        bundleIDs.filter { identifier(id, belongsTo: $0) }.max { $0.count < $1.count }
    }

    static let systemNamespaces = ["com.apple.", "group.com.apple.", "systemgroup.com.apple.", "apple.",
                                   "com.apple", "jp.co.apple."]

    public static func isAppleNamespace(_ id: String) -> Bool {
        let l = id.lowercased()
        return systemNamespaces.contains { l.hasPrefix($0) } || l == "apple"
            || l.contains(".com.apple.") || l.hasPrefix("groups.com.apple.")
    }

    /// Name-based match used only for entries that are not reverse-DNS identifiers.
    public static func nameMatches(_ key: String, names: [String]) -> Bool {
        let k = key.lowercased()
        for n in names {
            let l = n.lowercased()
            guard l.count >= 3 else { continue }
            if k == l || k == l.replacingOccurrences(of: " ", with: "") { return true }
        }
        return false
    }

    /// Crash reports are named "<Process>-<date>.ips" / "<Process>_<date>_<host>.crash".
    public static func crashReportMatches(_ fileName: String, names: [String]) -> Bool {
        let l = fileName.lowercased()
        return names.contains { n in
            let p = n.lowercased()
            return p.count >= 3 && (l.hasPrefix(p + "-") || l.hasPrefix(p + "_") || l.hasPrefix(p + "."))
        }
    }
}
