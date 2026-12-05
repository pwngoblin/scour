import Foundation

/// Support files whose owning app is no longer installed.
public struct LeftoverGroup: Identifiable, Sendable, Hashable {
    public var id: String { identifier }
    /// Best-guess bundle identifier of the removed app (e.g. `com.vendor.product`).
    public let identifier: String
    public var items: [FoundItem]
    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

public enum Leftovers {
    /// Kinds that are cheap to regenerate and never hold user documents.
    static let disposableKinds: Set<LibraryLocations.Kind> = [
        .caches, .preferences, .byHost, .savedState, .logs, .httpStorage, .webKit, .cookies, .appScripts
    ]

    /// Identifiers that look like bundle IDs but are written by frameworks / CLI tools, not apps.
    static let knownNonAppPrefixes: [String] = [
        "org.python.", "org.ruby-lang.", "com.oracle.java.", "org.mozilla.firefox.crashreporter",
        "com.microsoft.autoupdate", "com.microsoft.office.licensing", "com.microsoft.shared",
        "com.google.keystone", "com.google.GoogleUpdater", "org.sparkle-project.", "com.github.Electron",
        "com.crashlytics.", "io.sentry.", "com.plausiblelabs.", "org.swift.", "com.docker.helper",
        "com.local.scour", "org.cups.", "com.segment.", "com.install4j.", "is.workflow.", "com.amplitude.",
        "com.mixpanel.", "com.firebase.", "com.google.firebase."
    ]

    /// Group key: first three identifier components (`com.vendor.product`).
    public static func groupKey(_ id: String) -> String {
        id.split(separator: ".").prefix(3).joined(separator: ".")
    }

    /// - Parameters:
    ///   - installedIDs: bundle IDs of apps found on disk.
    ///   - isKnownToSystem: LaunchServices lookup (injected for testability).
    ///   - launchItems: used to treat launchd jobs whose program is missing as leftovers too.
    public static func find(entries: [LibraryLocations.Entry],
                            installedIDs: [String],
                            launchItems: [LaunchItem],
                            isKnownToSystem: (String) -> Bool) -> [LeftoverGroup] {
        var groups: [String: [FoundItem]] = [:]
        var lsCache: [String: Bool] = [:]
        let lowerInstalled = installedIDs.map { $0.lowercased() }
        let installedVendors = Set(lowerInstalled.map { $0.split(separator: ".").prefix(2).joined(separator: ".") })
        let launchByPlist = Dictionary(launchItems.map { ($0.plist.path, $0) }, uniquingKeysWith: { a, _ in a })

        func installedOwns(_ id: String) -> Bool {
            let l = id.lowercased()
            // Entry belongs to an installed app, or is a vendor/umbrella id of one (com.vendor.suite ⊂ com.vendor.suite.app).
            return lowerInstalled.contains { l == $0 || l.hasPrefix($0 + ".") || $0.hasPrefix(l + ".") }
        }
        func known(_ id: String) -> Bool {
            // Check the id and each parent id with ≥ 3 components.
            var parts = id.split(separator: ".").map(String.init)
            while parts.count >= 3 {
                let candidate = parts.joined(separator: ".")
                if let c = lsCache[candidate] { if c { return true } }
                else {
                    let k = isKnownToSystem(candidate)
                    lsCache[candidate] = k
                    if k { return true }
                }
                parts.removeLast()
            }
            return false
        }

        for e in entries {
            // Install receipts are package IDs, not app IDs; their payload may still be in use.
            guard e.kind != .diagnostics, e.kind != .receipts else { continue }
            let id = Matcher.normalizedIdentifier(e.key)
            guard Matcher.looksLikeBundleID(id), !Matcher.isAppleNamespace(id) else { continue }
            if knownNonAppPrefixes.contains(where: { id.lowercased().hasPrefix($0.lowercased()) }) { continue }

            // launchd jobs: leftover only when their program is gone.
            if e.kind == .launchAgents || e.kind == .launchDaemons {
                guard let li = launchByPlist[e.url.path], li.program != nil, !li.programExists else { continue }
            } else {
                if installedOwns(id) || known(id) { continue }
            }

            let vendor = id.lowercased().split(separator: ".").prefix(2).joined(separator: ".")
            var confidence: Matcher.Confidence = disposableKinds.contains(e.kind) || e.kind == .launchAgents
                || e.kind == .launchDaemons ? .high : .medium
            // Another app from the same vendor is installed: it may share this item (e.g. Office, 1Password).
            if installedVendors.contains(vendor) { confidence = .low }
            groups[groupKey(id), default: []].append(
                FoundItem(url: e.url, kind: e.kind, system: e.system, confidence: confidence))
        }
        return groups.map { LeftoverGroup(identifier: $0.key, items: $0.value) }
            .sorted { $0.identifier.localizedCaseInsensitiveCompare($1.identifier) == .orderedAscending }
    }
}
