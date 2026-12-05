import Foundation
import AppKit

public struct InstalledApp: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    /// CFBundleName / CFBundleDisplayName when different from the file name.
    public let altName: String?
    public let bundleID: String
    public let version: String
    public let executable: String?
    public let isSystem: Bool

    public init(url: URL, name: String, altName: String? = nil, bundleID: String, version: String,
                executable: String?, isSystem: Bool) {
        self.url = url; self.name = name; self.altName = altName; self.bundleID = bundleID
        self.version = version; self.executable = executable; self.isSystem = isSystem
    }
}

public enum AppCatalog {
    public static var searchRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications"),
         URL(fileURLWithPath: "/System/Applications")]
    }

    /// Reads a bundle's Info.plist with strict typed access (no NSBundle caching).
    public static func load(_ url: URL) -> InstalledApp? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL, options: .mappedIfSafe), data.count < 4 << 20,
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let info = obj as? [String: Any],
              let bid = info["CFBundleIdentifier"] as? String, !bid.isEmpty else { return nil }
        let fileName = url.deletingPathExtension().lastPathComponent
        let name = (info["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (info["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fileName
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        let ro = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        let isSystem = ro || url.path.hasPrefix("/System/")
        return InstalledApp(url: url, name: fileName, altName: name == fileName ? nil : name,
                            bundleID: bid, version: version,
                            executable: info["CFBundleExecutable"] as? String, isSystem: isSystem)
    }

    /// All app bundles in the standard roots (two levels deep, e.g. /Applications/Utilities).
    public static func installed(includeSystem: Bool = true) -> [InstalledApp] {
        let fm = FileManager.default
        var out: [InstalledApp] = []
        var seen = Set<String>()
        func visit(_ dir: URL, depth: Int) {
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
            for n in names where !n.hasPrefix(".") {
                let u = dir.appendingPathComponent(n)
                if n.hasSuffix(".app") {
                    let canon = u.resolvingSymlinksInPath().path
                    guard seen.insert(canon).inserted, let app = load(u) else { continue }
                    if includeSystem || !app.isSystem { out.append(app) }
                } else if depth > 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue,
                       !((try? u.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false) {
                        visit(u, depth: depth - 1)
                    }
                }
            }
        }
        for r in searchRoots { visit(r, depth: 2) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// True when LaunchServices knows an app with this bundle identifier anywhere on disk.
    public static func launchServicesKnows(_ bundleID: String) -> Bool {
        !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).isEmpty
    }
}
