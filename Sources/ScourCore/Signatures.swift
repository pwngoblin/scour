import Foundation

/// Indicator-of-compromise database. Strictly-typed JSON only (OWASP A08).
public struct SignatureDB: Codable, Sendable {
    public struct Family: Codable, Sendable, Hashable {
        public let name: String
        /// "high" (malware), "medium" (adware / PUP)
        public let severity: String
        /// fnmatch(3) patterns matched against absolute paths; `~` = home folder.
        public let paths: [String]?
        /// fnmatch(3) patterns matched against launchd labels.
        public let labels: [String]?
        /// Exact bundle identifiers.
        public let bundleIDs: [String]?
        /// Lower-case hex SHA-256 file hashes.
        public let sha256: [String]?
    }
    public let version: String
    public let families: [Family]

    static let maxBytes = 2 << 20

    public static func decode(_ data: Data) throws -> SignatureDB {
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let db = try JSONDecoder().decode(SignatureDB.self, from: data)
        // Reject absurd entries rather than trusting them.
        for f in db.families {
            let all = (f.paths ?? []) + (f.labels ?? []) + (f.bundleIDs ?? []) + (f.sha256 ?? [])
            guard f.name.count <= 128, all.allSatisfy({ !$0.isEmpty && $0.count <= 1024 }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            for h in f.sha256 ?? [] where h.count != 64 || !h.allSatisfy(\.isHexDigit) {
                throw CocoaError(.fileReadCorruptFile)
            }
            for p in f.paths ?? [] where p.contains("/../") || p == "*" || p == "/*" || p == "~/*" {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        return db
    }

    /// Optional user-maintained additions: ~/Library/Application Support/Scour/signatures.json
    public static var userFileURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Scour/signatures.json")
    }

    public static func loadAll() -> (db: [Family], version: String, userError: String?) {
        var families = (try? decode(Data(BuiltinSignatures.json.utf8)).families) ?? []
        var version = (try? decode(Data(BuiltinSignatures.json.utf8)).version) ?? "?"
        var err: String?
        if FileManager.default.fileExists(atPath: userFileURL.path) {
            do {
                let user = try decode(Data(contentsOf: userFileURL))
                families += user.families
                version += " + user \(user.version)"
            } catch {
                err = "Custom signatures.json ignored: \(error.localizedDescription)"
            }
        }
        return (families, version, err)
    }

    public static func expand(_ pattern: String) -> String {
        pattern.hasPrefix("~/") ? NSHomeDirectory() + pattern.dropFirst(1) : pattern
    }

    public static func glob(_ pattern: String, _ s: String) -> Bool {
        fnmatch(pattern, s, 0) == 0
    }
}
