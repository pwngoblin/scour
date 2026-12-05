import XCTest
@testable import ScourCore

final class AITests: XCTestCase {
    func tmp() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("scour-ai-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }

    func testOllamaSharedBlobKeptWhenOtherModelRemains() throws {
        let h = tmp(); defer { try? FileManager.default.removeItem(at: h) }
        let root = h.appendingPathComponent(".ollama/models")
        let man = root.appendingPathComponent("manifests/registry.ollama.ai/library")
        let blobs = root.appendingPathComponent("blobs")
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        let shared = "sha256:" + String(repeating: "a", count: 64), own = "sha256:" + String(repeating: "b", count: 64)
        for (n, d) in [("m1", [shared, own]), ("m2", [shared])] {
            let dir = man.appendingPathComponent(n); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let json = "{\"layers\":[" + d.map { "{\"digest\":\"\($0)\",\"size\":1}" }.joined(separator: ",") + "]}"
            try json.write(to: dir.appendingPathComponent("latest"), atomically: true, encoding: .utf8)
        }
        for d in [shared, own] { try Data(count: 4096).write(to: blobs.appendingPathComponent(d.replacingOccurrences(of: ":", with: "-"))) }
        let all = AIModelScanner.scan(home: h)
        XCTAssertEqual(Set(all.map(\.name)), ["m1:latest", "m2:latest"])
        let m1 = all.first { $0.name == "m1:latest" }!
        let plan = AIModelScanner.removalPlan(selected: [m1], all: all).map(\.lastPathComponent)
        XCTAssertTrue(plan.contains("latest")); XCTAssertTrue(plan.contains("sha256-" + String(repeating: "b", count: 64)))
        XCTAssertFalse(plan.contains("sha256-" + String(repeating: "a", count: 64)))
        let both = AIModelScanner.removalPlan(selected: all, all: all).map(\.lastPathComponent)
        XCTAssertTrue(both.contains("sha256-" + String(repeating: "a", count: 64)))
    }

    func testMCPRemoveKeepsOthersAndBacksUp() throws {
        let h = tmp(); defer { try? FileManager.default.removeItem(at: h) }
        let f = h.appendingPathComponent(".cursor/mcp.json")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"mcpServers":{"a":{"command":"npx","args":["x"]},"b":{"url":"https://e"}},"other":1}"#.write(to: f, atomically: true, encoding: .utf8)
        let servers = MCPScanner.scan(home: h)
        XCTAssertEqual(servers.map(\.name), ["a", "b"])
        XCTAssertNil(MCPScanner.remove(servers[0]))
        XCTAssertEqual(MCPScanner.scan(home: h).map(\.name), ["b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.path + ".scour-backup"))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: f.path + ".scour-backup")[.posixPermissions] as? Int, 0o600)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as! [String: Any]
        XCTAssertEqual(obj["other"] as? Int, 1)
    }

    func testClaudeCodeProjectServers() throws {
        let h = tmp(); defer { try? FileManager.default.removeItem(at: h) }
        try #"{"projects":{"/Users/x/app":{"mcpServers":{"db":{"command":"npx","args":["pg"],"env":{"K":"v"}}}},"/Users/x/empty":{"mcpServers":{}}}}"#
            .write(to: h.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
        let s = MCPScanner.scan(home: h)
        XCTAssertEqual(s.count, 1); XCTAssertEqual(s[0].name, "db"); XCTAssertEqual(s[0].client, "Claude Code · app")
        XCTAssertFalse(s[0].removable); XCTAssertEqual(s[0].envCount, 1)
    }
}
