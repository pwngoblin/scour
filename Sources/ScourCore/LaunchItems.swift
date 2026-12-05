import Foundation

public struct LaunchItem: Identifiable, Sendable, Hashable {
    public enum Domain: String, Sendable, CaseIterable {
        case userAgent = "User Agents"
        case globalAgent = "Global Agents"
        case daemon = "System Daemons"

        public var directory: URL {
            switch self {
            case .userAgent: return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/LaunchAgents")
            case .globalAgent: return URL(fileURLWithPath: "/Library/LaunchAgents")
            case .daemon: return URL(fileURLWithPath: "/Library/LaunchDaemons")
            }
        }
    }

    public var id: String { plist.path }
    public let plist: URL
    public let domain: Domain
    public let label: String
    public let program: String?
    public let arguments: [String]
    public let runAtLoad: Bool
    public let keepAlive: Bool
    public let disabledKey: Bool
    public let parseError: Bool
    public var loaded: Bool = false
    public var signature: SignInfo? = nil

    public var programExists: Bool {
        guard let p = program else { return false }
        return FileManager.default.fileExists(atPath: p)
    }

    /// The app bundle that contains the program, if any.
    public var owningApp: URL? {
        guard let p = program, let r = p.range(of: ".app/", options: .caseInsensitive) else { return nil }
        return URL(fileURLWithPath: String(p[..<r.lowerBound]) + ".app")
    }
}

public enum LaunchItems {
    static let interpreters: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "python", "python3",
                                            "perl", "ruby", "osascript", "node", "php", "env", "open"]

    public static func parse(_ url: URL, domain: LaunchItem.Domain) -> LaunchItem {
        let label0 = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: url), data.count < 1 << 20,
              let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let d = obj as? [String: Any] else {
            return LaunchItem(plist: url, domain: domain, label: label0, program: nil, arguments: [],
                              runAtLoad: false, keepAlive: false, disabledKey: false, parseError: true)
        }
        let args = (d["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        var program = (d["Program"] as? String) ?? args.first
        if let p = program, p.hasPrefix("~/") {
            program = NSHomeDirectory() + String(p.dropFirst(1))
        }
        // `/bin/sh -c …` or `/usr/bin/python3 script.py`: surface the script being run.
        if let p = program, interpreters.contains((p as NSString).lastPathComponent),
           let script = args.dropFirst().first(where: { $0.hasPrefix("/") && !$0.hasPrefix("-") }) {
            program = script
        }
        let keepAlive: Bool = {
            if let b = d["KeepAlive"] as? Bool { return b }
            return d["KeepAlive"] is [String: Any]
        }()
        return LaunchItem(plist: url, domain: domain, label: (d["Label"] as? String) ?? label0,
                          program: program, arguments: args,
                          runAtLoad: (d["RunAtLoad"] as? Bool) ?? false, keepAlive: keepAlive,
                          disabledKey: (d["Disabled"] as? Bool) ?? false, parseError: false)
    }

    /// Parses `launchctl print <domain>` service tables into a set of labels.
    public static func parseLoadedLabels(_ output: String) -> Set<String> {
        var labels = Set<String>()
        var inServices = false
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("services = {") { inServices = true; continue }
            if inServices {
                if line == "}" { inServices = false; continue }
                let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if cols.count >= 3 { labels.insert(String(cols[2])) }
            }
        }
        return labels
    }

    public static func loadedLabels() -> Set<String> {
        var s = Set<String>()
        let uid = getuid()
        for target in ["gui/\(uid)", "user/\(uid)", "system"] {
            if let r = try? Proc.run("/bin/launchctl", ["print", target], timeout: 15), r.ok {
                s.formUnion(parseLoadedLabels(r.stdout))
            }
        }
        return s
    }

    public static func scan(withSignatures: Bool = true) -> [LaunchItem] {
        let fm = FileManager.default
        let loaded = loadedLabels()
        var out: [LaunchItem] = []
        for domain in LaunchItem.Domain.allCases {
            guard let names = try? fm.contentsOfDirectory(atPath: domain.directory.path) else { continue }
            for n in names where n.hasSuffix(".plist") {
                var item = parse(domain.directory.appendingPathComponent(n), domain: domain)
                item.loaded = loaded.contains(item.label)
                if withSignatures, let p = item.program {
                    let target = item.owningApp ?? URL(fileURLWithPath: p)
                    item.signature = CodeSign.inspect(target)
                }
                out.append(item)
            }
        }
        return out.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// Unloads (best effort) then trashes the plist.
    public static func remove(_ items: [LaunchItem]) -> Remover.Report {
        let uid = getuid()
        for item in items where item.loaded {
            let target = item.domain == .daemon ? "system" : "gui/\(uid)"
            _ = try? Proc.run("/bin/launchctl", ["bootout", target, item.plist.path], timeout: 20)
        }
        return Remover.trash(items.map(\.plist))
    }

    /// Stops the job for this session without deleting anything.
    public static func unload(_ item: LaunchItem) -> Bool {
        let target = item.domain == .daemon ? "system" : "gui/\(getuid())"
        return (try? Proc.run("/bin/launchctl", ["bootout", target, item.plist.path], timeout: 20))?.ok ?? false
    }
}
