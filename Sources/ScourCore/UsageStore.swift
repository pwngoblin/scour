import Foundation

public enum UsageTool: String, Codable, CaseIterable, Sendable {
    case uninstaller, leftovers, malware, launchItems, spaceLens, aiModels, developer, purgeable
}

/// One cleanup action. Deliberately holds no file names or paths (privacy).
public struct UsageEvent: Codable, Sendable, Equatable {
    public var date: Date
    public var tool: UsageTool
    public var bytes: Int64
    public var items: Int
}

public struct UsageTotals: Codable, Sendable, Equatable {
    public var bytes: Int64 = 0
    public var items: Int = 0
    public var runs: Int = 0
}

public struct UsageData: Codable, Sendable, Equatable {
    public var version = 1
    public var since = Date()
    public var total = UsageTotals()
    public var byTool: [UsageTool: UsageTotals] = [:]
    /// Most recent actions only; totals above are never trimmed.
    public var events: [UsageEvent] = []
}

/// Tiny local statistics file: `~/Library/Application Support/Scour/usage.json`.
/// Directory 0700, file 0600, written atomically (create-exclusive temp file + rename), refused if it is a
/// symlink / not owned by the current user / larger than `maxFileSize`; values are clamped on load.
/// No paths, names or identifiers are ever stored, and nothing leaves the Mac.
public final class UsageStore: @unchecked Sendable {
    public static let maxEvents = 200
    static let maxFileSize = 256 << 10

    public let url: URL
    private let lock = NSLock()
    private var data: UsageData

    public static let shared = UsageStore(url: defaultURL)
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Scour", isDirectory: true).appendingPathComponent("usage.json")
    }

    public init(url: URL) {
        self.url = url
        self.data = Self.load(url) ?? UsageData()
    }

    public var snapshot: UsageData { lock.lock(); defer { lock.unlock() }; return data }

    @discardableResult
    public func record(_ tool: UsageTool, bytes: Int64, items: Int, date: Date = Date()) -> UsageData {
        let b = max(0, bytes), n = max(0, items)
        lock.lock(); defer { lock.unlock() }
        guard b > 0 || n > 0 else { return data }
        data.total.bytes &+= b; data.total.items += n; data.total.runs += 1
        var t = data.byTool[tool] ?? UsageTotals()
        t.bytes &+= b; t.items += n; t.runs += 1
        data.byTool[tool] = t
        data.events.append(UsageEvent(date: date, tool: tool, bytes: b, items: n))
        if data.events.count > Self.maxEvents { data.events.removeFirst(data.events.count - Self.maxEvents) }
        save()
        return data
    }

    public func reset() { lock.lock(); defer { lock.unlock() }; data = UsageData(); save() }

    // MARK: Persistence

    static func load(_ url: URL) -> UsageData? {
        guard var d: UsageData = SecureJSON.load(UsageData.self, from: url, maxSize: maxFileSize), d.version == 1 else { return nil }
        func clamp(_ t: inout UsageTotals) { t.bytes = max(0, t.bytes); t.items = max(0, t.items); t.runs = max(0, t.runs) }
        clamp(&d.total)
        for k in d.byTool.keys { clamp(&d.byTool[k]!) }
        d.events = Array(d.events.suffix(maxEvents)).filter { $0.bytes >= 0 && $0.items >= 0 }
        return d
    }

    private func save() { SecureJSON.save(data, to: url) }
}
