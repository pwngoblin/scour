import Foundation

/// An MCP server entry found in an AI client's configuration file.
public struct MCPServer: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    public let client: String
    public let command: String
    public let configURL: URL
    /// JSON path keys leading to the dictionary that holds this server (e.g. ["mcpServers"]).
    public let containerPath: [String]
    public let removable: Bool
    public let envCount: Int
    public let remote: Bool
}

public enum MCPScanner {
    struct Source { let client: String; let rel: String; let keys: [[String]]; let removable: Bool }
    static let sources: [Source] = [
        .init(client: "Claude Desktop", rel: "Library/Application Support/Claude/claude_desktop_config.json", keys: [["mcpServers"]], removable: true),
        .init(client: "Claude Code", rel: ".claude.json", keys: [["mcpServers"]], removable: false),
        .init(client: "Cursor", rel: ".cursor/mcp.json", keys: [["mcpServers"]], removable: true),
        .init(client: "Windsurf", rel: ".codeium/windsurf/mcp_config.json", keys: [["mcpServers"]], removable: true),
        .init(client: "VS Code", rel: "Library/Application Support/Code/User/mcp.json", keys: [["servers"], ["mcpServers"]], removable: true),
        .init(client: "Zed", rel: ".config/zed/settings.json", keys: [["context_servers"]], removable: false),
    ]

    public static func scan(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [MCPServer] {
        var out: [MCPServer] = []
        for s in sources {
            let url = home.appendingPathComponent(s.rel)
            guard let data = try? Data(contentsOf: url), data.count < 8 << 20,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for keys in s.keys {
                guard let dict = dig(obj, keys) else { continue }
                for (name, v) in dict.sorted(by: { $0.key < $1.key }) {
                    guard let e = v as? [String: Any] else { continue }
                    let remote = e["url"] != nil || e["serverUrl"] != nil
                    var cmd = (e["command"] as? String) ?? (e["url"] as? String) ?? (e["serverUrl"] as? String) ?? "—"
                    if let a = e["args"] as? [String] { cmd += " " + a.joined(separator: " ") }
                    out.append(MCPServer(id: "\(s.client):\(keys.joined(separator: ".")):\(name)", name: name, client: s.client,
                                         command: cmd, configURL: url, containerPath: keys, removable: s.removable,
                                         envCount: (e["env"] as? [String: Any])?.count ?? 0, remote: remote))
                }
            }
        }
        out += claudeCodeProjects(home: home)
        return out
    }

    /// Claude Code keeps per-project servers under `projects.<path>.mcpServers` in ~/.claude.json (read-only here).
    static func claudeCodeProjects(home: URL) -> [MCPServer] {
        let url = home.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url), data.count < 32 << 20,
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let projects = obj["projects"] as? [String: Any] else { return [] }
        var out: [MCPServer] = []
        for (path, v) in projects.sorted(by: { $0.key < $1.key }) {
            guard let p = v as? [String: Any], let servers = p["mcpServers"] as? [String: Any] else { continue }
            let proj = (path as NSString).lastPathComponent
            for (name, sv) in servers.sorted(by: { $0.key < $1.key }) {
                guard let e = sv as? [String: Any] else { continue }
                let remote = e["url"] != nil
                var cmd = (e["command"] as? String) ?? (e["url"] as? String) ?? "—"
                if let a = e["args"] as? [String] { cmd += " " + a.joined(separator: " ") }
                out.append(MCPServer(id: "Claude Code:\(path):\(name)", name: name, client: "Claude Code · \(proj)", command: cmd,
                                     configURL: url, containerPath: ["projects", path, "mcpServers"], removable: false,
                                     envCount: (e["env"] as? [String: Any])?.count ?? 0, remote: remote))
            }
        }
        return out
    }

    static func dig(_ o: [String: Any], _ keys: [String]) -> [String: Any]? {
        var cur: Any = o
        for k in keys { guard let d = cur as? [String: Any], let n = d[k] else { return nil }; cur = n }
        return cur as? [String: Any]
    }

    /// Removes the server entry, after saving `<file>.scour-backup`. Returns an error message or nil.
    public static func remove(_ server: MCPServer) -> String? {
        guard server.removable else { return "This config is managed by the client. Use its own command to remove it." }
        let url = server.configURL
        guard let data = try? Data(contentsOf: url),
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return "Config could not be read." }
        func strip(_ d: inout [String: Any], _ keys: ArraySlice<String>) -> Bool {
            guard let k = keys.first else { return false }
            if keys.count == 1 {
                guard var inner = d[k] as? [String: Any], inner.removeValue(forKey: server.name) != nil else { return false }
                d[k] = inner; return true
            }
            guard var inner = d[k] as? [String: Any], strip(&inner, keys.dropFirst()) else { return false }
            d[k] = inner; return true
        }
        guard strip(&root, server.containerPath[...]) else { return "Server entry not found (config changed?)." }
        do {
            // Configs usually hold API keys: the backup is private (0600) and the rewritten file keeps its original mode.
            var st = stat()
            let mode = lstat(url.path, &st) == 0 ? mode_t(st.st_mode & 0o777) : 0o600
            let backup = url.appendingPathExtension("scour-backup")
            let fd = open(backup.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return "Could not save a backup; nothing was changed." }
            fchmod(fd, 0o600)
            let wrote = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) } == data.count
            close(fd)
            guard wrote else { return "Could not save a backup; nothing was changed." }
            let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try out.write(to: url, options: .atomic)
            chmod(url.path, mode)
            return nil
        } catch { return error.localizedDescription }
    }

    /// Runtime caches that MCP servers launched via npx / uvx leave behind.
    public static func runtimeCaches(home: URL = URL(fileURLWithPath: NSHomeDirectory())) -> [(name: String, url: URL, size: Int64)] {
        [("npx cache (MCP servers via npx)", ".npm/_npx"), ("uv cache (MCP servers via uvx)", ".cache/uv"),
         ("Playwright browsers", "Library/Caches/ms-playwright")].compactMap { n, rel in
            let u = home.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: u.path) else { return nil }
            return (n, u, DiskSize.allocated(u))
        }
    }
}
