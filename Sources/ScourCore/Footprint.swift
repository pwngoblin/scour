import Foundation

/// A file or folder on disk attributed to an app (installed or uninstalled).
public struct FoundItem: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let kind: LibraryLocations.Kind
    public let system: Bool
    public let confidence: Matcher.Confidence
    public var size: Int64 = 0

    public init(url: URL, kind: LibraryLocations.Kind, system: Bool, confidence: Matcher.Confidence, size: Int64 = 0) {
        self.url = url; self.kind = kind; self.system = system; self.confidence = confidence; self.size = size
    }

    /// Pre-selected for removal only when it is safe to do so without review.
    public var selectedByDefault: Bool {
        confidence == .high && !kind.mayContainUserData
    }
}

public enum Footprint {
    /// Everything belonging to `app`: the bundle plus its support files.
    /// - Parameter installedIDs: bundle IDs of all *other* installed apps; used so that a more
    ///   specific owner (e.g. `com.vendor.app.beta`) keeps its files.
    public static func related(to app: InstalledApp,
                               installedIDs: [String],
                               entries: [LibraryLocations.Entry],
                               launchItems: [LaunchItem]) -> [FoundItem] {
        var out: [FoundItem] = [FoundItem(url: app.url, kind: .application, system: false, confidence: .high)]
        var seen: Set<String> = [app.url.path]
        let names = [app.name, app.altName, app.executable].compactMap { $0 }
        let allIDs = installedIDs + [app.bundleID]

        func add(_ e: LibraryLocations.Entry, _ c: Matcher.Confidence) {
            guard seen.insert(e.url.path).inserted else { return }
            out.append(FoundItem(url: e.url, kind: e.kind, system: e.system, confidence: c))
        }

        for e in entries {
            let ident = Matcher.normalizedIdentifier(e.key)
            if e.kind == .receipts {
                if Matcher.identifier(ident, belongsTo: app.bundleID),
                   Matcher.owner(of: ident, among: allIDs) == app.bundleID { add(e, .medium) }
                continue
            }
            if e.kind == .diagnostics {
                if Matcher.crashReportMatches(e.url.lastPathComponent, names: names) { add(e, .high) }
                continue
            }
            if Matcher.looksLikeBundleID(ident) {
                if Matcher.owner(of: ident, among: allIDs) == app.bundleID {
                    add(e, .high)
                }
            } else if [.appSupport, .caches, .logs, .webKit, .httpStorage].contains(e.kind),
                      Matcher.nameMatches(e.key, names: names) {
                // Folder named after the app, e.g. "~/Library/Application Support/Slack".
                add(e, .medium)
            } else if [.appSupport, .caches, .logs].contains(e.kind) {
                // Vendor/product nesting, e.g. "Application Support/Google/Chrome" for "Google Chrome".
                // Only the product subfolder is taken; the vendor folder may be shared.
                for n in [app.name, app.altName].compactMap({ $0 }) {
                    let prefix = e.key + " "
                    guard e.key.count >= 2, n.count > prefix.count,
                          n.lowercased().hasPrefix(prefix.lowercased()) else { continue }
                    let product = String(n.dropFirst(prefix.count))
                    let child = e.url.appendingPathComponent(product, isDirectory: true)
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue,
                       seen.insert(child.path).inserted {
                        out.append(FoundItem(url: child, kind: e.kind, system: e.system, confidence: .medium))
                    }
                }
            }
        }

        // Launch agents/daemons whose program lives inside the bundle, or whose label is ours.
        for li in launchItems {
            let insideBundle = li.program.map { $0.hasPrefix(app.url.path + "/") } ?? false
            let ours = Matcher.owner(of: li.label, among: allIDs) == app.bundleID
            if insideBundle || ours, seen.insert(li.plist.path).inserted {
                out.append(FoundItem(url: li.plist, kind: li.domain == .daemon ? .launchDaemons : .launchAgents,
                                     system: li.domain != .userAgent, confidence: .high))
            }
            // Privileged helper tools referenced by a matched daemon.
            if (insideBundle || ours), let p = li.program, p.hasPrefix("/Library/PrivilegedHelperTools/"),
               seen.insert(p).inserted {
                out.append(FoundItem(url: URL(fileURLWithPath: p), kind: .helpers, system: true, confidence: .high))
            }
        }
        return out
    }
}
