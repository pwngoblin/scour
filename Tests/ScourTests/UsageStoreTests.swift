import XCTest
@testable import ScourCore

final class UsageStoreTests: XCTestCase {
    func tmpURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("scour-usage-\(UUID().uuidString)/Scour/usage.json")
    }

    func testRecordPersistsWithTightPermissions() throws {
        let u = tmpURL(); defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent().deletingLastPathComponent()) }
        let s = UsageStore(url: u)
        s.record(.spaceLens, bytes: 5_000_000, items: 2)
        s.record(.aiModels, bytes: 1_000, items: 1)
        let again = UsageStore(url: u).snapshot
        XCTAssertEqual(again.total.bytes, 5_001_000); XCTAssertEqual(again.total.items, 3); XCTAssertEqual(again.total.runs, 2)
        XCTAssertEqual(again.byTool[.spaceLens]?.bytes, 5_000_000)
        let f = try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as? Int
        let d = try FileManager.default.attributesOfItem(atPath: u.deletingLastPathComponent().path)[.posixPermissions] as? Int
        XCTAssertEqual(f, 0o600); XCTAssertEqual(d, 0o700)
        XCTAssertLessThan(try Data(contentsOf: u).count, 2_000)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: u.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, ["usage.json"])          // no stray temp files
    }

    func testEventCapKeepsTotals() {
        let u = tmpURL(); defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent().deletingLastPathComponent()) }
        let s = UsageStore(url: u)
        for _ in 0..<(UsageStore.maxEvents + 50) { s.record(.malware, bytes: 10, items: 1) }
        XCTAssertEqual(s.snapshot.events.count, UsageStore.maxEvents)
        XCTAssertEqual(s.snapshot.total.bytes, Int64(10 * (UsageStore.maxEvents + 50)))
    }

    func testRejectsCorruptSymlinkedAndNegative() throws {
        let u = tmpURL(); let dir = u.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "not json".write(to: u, atomically: true, encoding: .utf8)
        XCTAssertEqual(UsageStore(url: u).snapshot.total.bytes, 0)
        try? FileManager.default.removeItem(at: u)
        let real = dir.appendingPathComponent("real.json")
        try #"{"version":1,"since":"2026-01-01T00:00:00Z","total":{"bytes":9,"items":1,"runs":1},"byTool":{},"events":[]}"#.write(to: real, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: u, withDestinationURL: real)
        XCTAssertEqual(UsageStore(url: u).snapshot.total.bytes, 0)          // symlink refused
        try? FileManager.default.removeItem(at: u)
        try #"{"version":1,"since":"2026-01-01T00:00:00Z","total":{"bytes":-5,"items":-1,"runs":1},"byTool":{},"events":[]}"#.write(to: u, atomically: true, encoding: .utf8)
        XCTAssertEqual(UsageStore(url: u).snapshot.total.bytes, 0)          // clamped
        XCTAssertEqual(UsageStore(url: u).record(.spaceLens, bytes: -9, items: 0).total.bytes, 0)  // negatives ignored
    }
}
