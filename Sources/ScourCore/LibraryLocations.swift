import Foundation

/// Where apps leave support files on macOS.
public enum LibraryLocations {
    public enum Kind: String, Sendable, CaseIterable {
        case appSupport = "Application Support"
        case caches = "Caches"
        case preferences = "Preferences"
        case byHost = "Preferences (ByHost)"
        case containers = "Containers"
        case groupContainers = "Group Containers"
        case appScripts = "Application Scripts"
        case savedState = "Saved State"
        case logs = "Logs"
        case diagnostics = "Crash Reports"
        case httpStorage = "HTTP Storage"
        case webKit = "WebKit Data"
        case cookies = "Cookies"
        case launchAgents = "Launch Agents"
        case launchDaemons = "Launch Daemons"
        case helpers = "Privileged Helpers"
        case plugins = "Plug-ins"
        case prefPanes = "Preference Panes"
        case receipts = "Install Receipts"
        case application = "Application"

        /// Locations that may hold user-created data; never pre-selected for removal.
        public var mayContainUserData: Bool {
            switch self {
            case .appSupport, .containers, .groupContainers: return true
            default: return false
            }
        }

        public var symbol: String {
            switch self {
            case .appSupport: return "folder"
            case .caches: return "internaldrive"
            case .preferences, .byHost: return "gearshape"
            case .containers, .groupContainers: return "shippingbox"
            case .appScripts: return "applescript"
            case .savedState: return "macwindow"
            case .logs, .diagnostics: return "doc.text"
            case .httpStorage, .webKit, .cookies: return "globe"
            case .launchAgents, .launchDaemons: return "bolt.horizontal"
            case .helpers: return "lock.shield"
            case .plugins, .prefPanes: return "puzzlepiece.extension"
            case .receipts: return "doc.plaintext"
            case .application: return "macwindow"
            }
        }
    }

    public struct Location: Sendable {
        public let url: URL
        public let kind: Kind
        public let system: Bool
    }

    /// Top-level folders inside ~/Library and /Library that must themselves never be deleted.
    public static let standardSubfolders: [String] = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers",
        "Group Containers", "Application Scripts", "Saved Application State", "Logs",
        "Logs/DiagnosticReports", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "LaunchDaemons",
        "PrivilegedHelperTools", "Internet Plug-Ins", "PreferencePanes", "Extensions", "Fonts",
        "Keychains", "Mail", "Messages", "Safari", "Mobile Documents", "CloudStorage", "Frameworks",
        "Audio", "Audio/Plug-Ins", "Audio/Plug-Ins/HAL", "Audio/Plug-Ins/Components", "Developer",
        "Services", "Scripts", "Printers", "Sounds", "Spelling", "Calendars", "Photos", "Group Containers",
        "Application Support/CrashReporter", "Autosave Information", "Accounts", "Assistants",
        "ColorSync", "Containers", "Favorites", "Input Methods", "Keyboard Layouts", "Metadata",
        "QuickLook", "Screen Savers", "Shortcuts", "Staging", "StagedExtensions", "SystemExtensions",
        "Updates", "Widgets", "Biome", "Daemon Containers", "DuetExpertCenter", "IntelligencePlatform",
        "Trial", "Weather", "studentd", "Sharing", "Suggestions", "Passes", "Reminders"
    ]

    public static func all(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [Location] {
        let u = home.appendingPathComponent("Library", isDirectory: true)
        let s = URL(fileURLWithPath: "/Library", isDirectory: true)
        func L(_ base: URL, _ sub: String, _ kind: Kind, _ system: Bool) -> Location {
            Location(url: base.appendingPathComponent(sub, isDirectory: true), kind: kind, system: system)
        }
        return [
            L(u, "Application Support", .appSupport, false),
            L(u, "Caches", .caches, false),
            L(u, "Preferences", .preferences, false),
            L(u, "Preferences/ByHost", .byHost, false),
            L(u, "Containers", .containers, false),
            L(u, "Group Containers", .groupContainers, false),
            L(u, "Application Scripts", .appScripts, false),
            L(u, "Saved Application State", .savedState, false),
            L(u, "Logs", .logs, false),
            L(u, "Logs/DiagnosticReports", .diagnostics, false),
            L(u, "HTTPStorages", .httpStorage, false),
            L(u, "WebKit", .webKit, false),
            L(u, "Cookies", .cookies, false),
            L(u, "LaunchAgents", .launchAgents, false),
            L(u, "Internet Plug-Ins", .plugins, false),
            L(u, "PreferencePanes", .prefPanes, false),
            L(s, "Application Support", .appSupport, true),
            L(s, "Caches", .caches, true),
            L(s, "Preferences", .preferences, true),
            L(s, "Logs", .logs, true),
            L(s, "LaunchAgents", .launchAgents, true),
            L(s, "LaunchDaemons", .launchDaemons, true),
            L(s, "PrivilegedHelperTools", .helpers, true),
            L(s, "Internet Plug-Ins", .plugins, true),
            L(s, "PreferencePanes", .prefPanes, true),
            Location(url: URL(fileURLWithPath: "/private/var/db/receipts", isDirectory: true), kind: .receipts, system: true)
        ]
    }

    /// One entry found directly inside a library location.
    public struct Entry: Sendable, Hashable {
        public let url: URL
        public let kind: Kind
        public let system: Bool
        /// Name with well-known suffixes removed (e.g. `.plist`, `.savedState`).
        public let key: String
    }

    static let strippableSuffixes = [".plist", ".savedState", ".binarycookies", ".log", ".bom",
                                     ".crash", ".ips", ".diag", ".prefPane", ".plugin"]

    public static func key(for name: String) -> String {
        var k = name
        var changed = true
        while changed {
            changed = false
            for s in strippableSuffixes where k.count > s.count && k.lowercased().hasSuffix(s.lowercased()) {
                k = String(k.dropLast(s.count)); changed = true
            }
        }
        return k
    }

    /// Like `key(for:)` but also strips log-rotation suffixes: `warp.log.old.4` → `warp`,
    /// `app.log.1` → `app`. Only applied to Logs, where a numeric last component is never a bundle ID.
    public static func logKey(for name: String) -> String {
        var k = name
        var changed = true
        while changed {
            changed = false
            if let dot = k.lastIndex(of: "."), dot != k.startIndex {
                let tail = k[k.index(after: dot)...].lowercased()
                if (!tail.isEmpty && tail.allSatisfy(\.isNumber)) || ["old", "bak", "gz"].contains(tail) {
                    k = String(k[..<dot]); changed = true
                }
            }
            let stripped = key(for: k)
            if stripped != k { k = stripped; changed = true }
        }
        return k
    }

    /// Lists every direct child of every library location (single level, cheap).
    public static func entries(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [Entry] {
        let fm = FileManager.default
        var out: [Entry] = []
        for loc in all(home: home) {
            guard let names = try? fm.contentsOfDirectory(atPath: loc.url.path) else { continue }
            for n in names where n != ".DS_Store" && n != ".localized" {
                if loc.kind == .preferences && n == "ByHost" { continue }
                if loc.kind == .logs && n == "DiagnosticReports" { continue }
                out.append(Entry(url: loc.url.appendingPathComponent(n), kind: loc.kind,
                                 system: loc.system, key: loc.kind == .logs ? logKey(for: n) : key(for: n)))
            }
        }
        return out
    }
}
