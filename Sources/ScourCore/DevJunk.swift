import Foundation

/// Rebuildable developer data: tool caches and per-project build folders.
public struct DevJunk: Identifiable, Sendable, Hashable {
    public enum Category: String, CaseIterable, Sendable {
        case xcode = "Xcode", packageCaches = "Package Manager Caches", projects = "Project Build Folders"
        public var symbol: String {
            switch self {
            case .xcode: return "hammer"
            case .packageCaches: return "shippingbox"
            case .projects: return "folder.badge.gearshape"
            }
        }
    }
    /// `safe` is regenerated automatically; `review` may hold work you still want (archives, old device data).
    public enum Risk: Sendable { case safe, review }

    public var id: String { url.path }
    public let name: String
    public let detail: String
    public let category: Category
    public let risk: Risk
    public let url: URL
    public let size: Int64
    public let modified: Date?
}

public enum DevJunkScanner {
    static let caches: [(name: String, rel: String, cat: DevJunk.Category, risk: DevJunk.Risk, detail: String)] = [
        ("Xcode DerivedData", "Library/Developer/Xcode/DerivedData", .xcode, .safe, "Build products and indexes. Xcode rebuilds them."),
        ("Xcode Archives", "Library/Developer/Xcode/Archives", .xcode, .review, "App archives you may still need for symbolication or re-export."),
        ("iOS Device Support", "Library/Developer/Xcode/iOS DeviceSupport", .xcode, .safe, "Symbols copied from devices. Re-downloaded when you plug them in."),
        ("Simulator Caches", "Library/Developer/CoreSimulator/Caches", .xcode, .safe, "Simulator dyld caches."),
        ("SwiftPM Cache", "Library/Caches/org.swift.swiftpm", .packageCaches, .safe, "Downloaded Swift packages."),
        ("Homebrew Downloads", "Library/Caches/Homebrew", .packageCaches, .safe, "Downloaded bottles and casks."),
        ("npm Cache", ".npm/_cacache", .packageCaches, .safe, "Downloaded npm tarballs."),
        ("Yarn Cache", "Library/Caches/Yarn", .packageCaches, .safe, "Downloaded Yarn packages."),
        ("pnpm Store", "Library/pnpm/store", .packageCaches, .safe, "Content-addressed package store."),
        ("pip Cache", "Library/Caches/pip", .packageCaches, .safe, "Downloaded Python wheels."),
        ("CocoaPods Cache", "Library/Caches/CocoaPods", .packageCaches, .safe, "Downloaded pods."),
        ("Cargo Registry Cache", ".cargo/registry/cache", .packageCaches, .safe, "Downloaded Rust crates."),
        ("Gradle Caches", ".gradle/caches", .packageCaches, .safe, "Downloaded dependencies and build caches."),
        ("Go Build Cache", "Library/Caches/go-build", .packageCaches, .safe, "Compiled Go packages."),
        ("Composer Cache", ".composer/cache", .packageCaches, .safe, "Downloaded PHP packages."),
    ]

    /// Folders that usually contain projects; searched a few levels deep.
    static let projectRoots = ["Developer", "Projects", "Code", "src", "dev", "work", "Documents", "Desktop", "Stuff", "repos", "git", "GitHub"]

    public static func scan(home: URL = URL(fileURLWithPath: NSHomeDirectory()), cancelled: () -> Bool = { false }) -> [DevJunk] {
        var out: [DevJunk] = []
        let fm = FileManager.default
        for c in caches {
            let u = home.appendingPathComponent(c.rel)
            guard fm.fileExists(atPath: u.path) else { continue }
            let size = DiskSize.allocated(u)
            guard size > 1 << 20 else { continue }
            out.append(DevJunk(name: c.name, detail: c.detail, category: c.cat, risk: c.risk, url: u, size: size, modified: mod(u)))
        }
        for r in projectRoots {
            if cancelled() { break }
            findProjects(in: home.appendingPathComponent(r), depth: 0, into: &out, cancelled: cancelled)
        }
        return out.sorted { $0.size > $1.size }
    }

    /// Build-folder rules: the folder name plus a sibling file that proves it is generated, not user data.
    static let rules: [(dir: String, marker: [String], label: String)] = [
        ("node_modules", ["package.json"], "npm dependencies"),
        ("target", ["Cargo.toml"], "Rust build output"),
        (".build", ["Package.swift"], "SwiftPM build output"),
        ("Pods", ["Podfile"], "CocoaPods dependencies"),
        ("__pycache__", [], "Python bytecode"),
        (".venv", ["pyproject.toml", "requirements.txt", "setup.py"], "Python virtual environment"),
        ("venv", ["pyproject.toml", "requirements.txt", "setup.py"], "Python virtual environment"),
        ("build", ["build.gradle", "build.gradle.kts"], "Gradle build output"),
        (".gradle", ["build.gradle", "build.gradle.kts", "settings.gradle"], "Gradle project cache"),
    ]

    static func findProjects(in dir: URL, depth: Int, into out: inout [DevJunk], cancelled: () -> Bool) {
        guard depth <= 4, !cancelled() else { return }
        let fm = FileManager.default
        guard let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                     options: []) else { return }
        let names = Set(kids.map(\.lastPathComponent))
        for k in kids {
            let n = k.lastPathComponent
            let v = try? k.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard v?.isDirectory == true, v?.isSymbolicLink != true else { continue }
            if let rule = rules.first(where: { $0.dir == n }) {
                if rule.marker.isEmpty || rule.marker.contains(where: names.contains) {
                    let size = DiskSize.allocated(k)
                    if size > 5 << 20 {
                        let proj = dir.lastPathComponent
                        out.append(DevJunk(name: "\(proj)/\(n)", detail: rule.label + " in \(dir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))",
                                           category: .projects, risk: .safe, url: k, size: size, modified: mod(dir)))
                    }
                }
                continue                                    // never descend into build folders
            }
            if n == ".git" || n == "Library" || n.hasSuffix(".app") || n.hasSuffix(".photoslibrary") { continue }
            findProjects(in: k, depth: depth + 1, into: &out, cancelled: cancelled)
        }
    }

    static func mod(_ u: URL) -> Date? { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
}
