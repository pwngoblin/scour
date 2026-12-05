import Foundation

/// Something Docker is storing that can be removed. Removal goes through Docker itself (it knows what is in use).
public struct DockerItem: Identifiable, Sendable, Hashable {
    public enum Kind: String, CaseIterable, Sendable {
        case image = "Images", container = "Stopped Containers", volume = "Volumes", buildCache = "Build Cache"
        public var symbol: String {
            switch self {
            case .image: return "square.stack.3d.up"
            case .container: return "shippingbox"
            case .volume: return "cylinder"
            case .buildCache: return "hammer"
            }
        }
    }
    public var id: String { kind.rawValue + ":" + ref }
    public let kind: Kind
    /// Identifier passed to docker (image/container ID, volume name). Empty for the build cache as a whole.
    public let ref: String
    public let name: String
    public let detail: String
    public let size: Int64
    public let inUse: Bool
}

public enum DockerScanner {
    public static let candidates = ["/Applications/Docker.app/Contents/Resources/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker"]
    public static var binary: String? { candidates.first { FileManager.default.isExecutableFile(atPath: $0) } }
    static var env: [String: String] { ["HOME": NSHomeDirectory()] }

    /// Disk image used by Docker Desktop; counts even when the daemon is stopped.
    public static var diskImage: (url: URL, size: Int64)? {
        let u = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
        guard FileManager.default.fileExists(atPath: u.path) else { return nil }
        return (u, DiskSize.allocated(u))
    }

    public enum Result: Sendable {
        case unavailable                  // no docker CLI
        case daemonDown(String)           // CLI present, daemon not reachable
        case items([DockerItem])
    }

    public static func scan() -> Result {
        guard let bin = binary else { return .unavailable }
        guard let r = try? Proc.run(bin, ["system", "df", "-v", "--format", "json"], timeout: 60, extraEnvironment: env) else {
            return .daemonDown("Docker did not respond.")
        }
        guard r.ok else { return .daemonDown(r.stderr.split(separator: "\n").first.map(String.init) ?? "Docker is not running.") }
        return .items(parse(r.stdout))
    }

    // MARK: Parsing (tolerant: field names/types differ between Docker releases)

    static func parse(_ text: String) -> [DockerItem] {
        guard let data = text.data(using: .utf8), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        func arr(_ keys: [String]) -> [[String: Any]] { for k in keys { if let a = root[k] as? [[String: Any]] { return a } }; return [] }
        func str(_ d: [String: Any], _ keys: [String]) -> String { for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }; return "" }
        var out: [DockerItem] = []

        for i in arr(["Images"]) {
            let id = str(i, ["ID", "Id", "ImageID"]).replacingOccurrences(of: "sha256:", with: "")
            guard isValidID(id) else { continue }
            var name = str(i, ["Repository"])
            if !name.isEmpty { let tag = str(i, ["Tag"]); name += tag.isEmpty ? "" : ":" + tag }
            if name.isEmpty, let t = (i["RepoTags"] as? [String])?.first { name = t }
            if name.isEmpty || name.hasPrefix("<none>") { name = "<untagged> " + id.prefix(12) }
            let containers = count(i["Containers"])
            let size = bytes(i["UniqueSize"]) ?? bytes(i["Size"]) ?? 0
            out.append(DockerItem(kind: .image, ref: id, name: name,
                                  detail: containers > 0 ? "Used by \(containers) container\(containers == 1 ? "" : "s")" : "Not used by any container",
                                  size: size, inUse: containers > 0))
        }
        for c in arr(["Containers"]) {
            let id = str(c, ["ID", "Id"])
            let state = str(c, ["State", "Status"]).lowercased()
            guard isValidID(id), !state.hasPrefix("running"), !state.hasPrefix("up") else { continue }
            let nm = str(c, ["Names"]).isEmpty ? ((c["Names"] as? [String])?.first ?? id) : str(c, ["Names"])
            out.append(DockerItem(kind: .container, ref: id, name: nm.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                                  detail: "From \(str(c, ["Image"]))", size: bytes(c["Size"]) ?? bytes(c["SizeRw"]) ?? 0, inUse: false))
        }
        for v in arr(["Volumes"]) {
            let name = str(v, ["Name", "VolumeName"])
            guard isValidVolumeName(name) else { continue }
            let usage = v["UsageData"] as? [String: Any]
            let links = count(v["Links"] ?? usage?["RefCount"])
            out.append(DockerItem(kind: .volume, ref: name, name: name,
                                  detail: links > 0 ? "In use by \(links) container\(links == 1 ? "" : "s")" : "Unused. May hold database or app data",
                                  size: bytes(v["Size"]) ?? bytes(usage?["Size"]) ?? 0, inUse: links > 0))
        }
        let cache = arr(["BuildCache"])
        func flag(_ d: [String: Any], _ k: String) -> Bool { (d[k] as? Bool) ?? ((d[k] as? String) == "true") }
        // `builder prune` only frees entries that are neither in use nor shared with other layers.
        func busy(_ d: [String: Any]) -> Bool { flag(d, "InUse") || flag(d, "Shared") }
        let cacheBytes = cache.filter { !busy($0) }.reduce(Int64(0)) { $0 + (bytes($1["Size"]) ?? 0) }
        if cacheBytes > 0 {
            out.append(DockerItem(kind: .buildCache, ref: "", name: "Build cache", detail: "Layers from previous docker build runs", size: cacheBytes, inUse: false))
        }
        return out.sorted { $0.size > $1.size }
    }

    static func count(_ v: Any?) -> Int {
        if let n = v as? Int { return n }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }

    /// Accepts bytes as a number or a human string such as "1.2GB", "512 MB", "0B".
    static func bytes(_ v: Any?) -> Int64? {
        if let n = v as? Int64 { return n }
        if let n = v as? Int { return Int64(n) }
        if let d = v as? Double { return Int64(d) }
        guard var s = v as? String else { return nil }
        s = s.split(separator: "(").first.map(String.init) ?? s       // "0B (virtual 1GB)"
        s = s.trimmingCharacters(in: .whitespaces).uppercased()
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("B", 1)]
        for (u, m) in units where s.hasSuffix(u) {
            if let n = Double(s.dropLast(u.count).trimmingCharacters(in: .whitespaces)) { return Int64(n * m) }
        }
        return Int64(s)
    }

    static func isValidID(_ s: String) -> Bool { s.range(of: #"^[a-f0-9]{12,64}$"#, options: .regularExpression) != nil }
    static func isValidVolumeName(_ s: String) -> Bool { s.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,254}$"#, options: .regularExpression) != nil }

    // MARK: Removal

    public struct RemoveReport: Sendable { public var removed: [DockerItem] = []; public var bytes: Int64 = 0; public var errors: [String] = [] }

    /// Removes through the docker CLI (never `-f`: Docker refuses anything still in use). Arguments are validated, no shell.
    public static func remove(_ items: [DockerItem]) -> RemoveReport {
        var rep = RemoveReport()
        guard let bin = binary else { rep.errors.append("Docker CLI not found."); return rep }
        for it in items {
            let args: [String]
            switch it.kind {
            case .image: guard isValidID(it.ref) else { continue }; args = ["image", "rm", it.ref]
            case .container: guard isValidID(it.ref) else { continue }; args = ["container", "rm", it.ref]
            case .volume: guard isValidVolumeName(it.ref) else { continue }; args = ["volume", "rm", it.ref]
            case .buildCache: args = ["builder", "prune", "--force"]
            }
            do {
                let r = try Proc.run(bin, args, timeout: 300, extraEnvironment: env)
                if r.ok { rep.removed.append(it); rep.bytes += it.size }
                else { rep.errors.append("\(it.name): " + (r.stderr.split(separator: "\n").first.map(String.init) ?? "Docker refused")) }
            } catch { rep.errors.append("\(it.name): \(error.localizedDescription)") }
        }
        return rep
    }
}
