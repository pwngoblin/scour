import XCTest
@testable import ScourCore

final class DevJunkTests: XCTestCase {
    func testFindsBuildFoldersOnlyWithMarkers() throws {
        let fm = FileManager.default
        let h = fm.temporaryDirectory.appendingPathComponent("scour-dev-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: h) }
        func mk(_ rel: String, bytes: Int = 0) throws {
            let u = h.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: u)
        }
        try mk("Code/web/package.json", bytes: 10); try mk("Code/web/node_modules/x/big.bin", bytes: 6 << 20)
        try mk("Code/notes/node_modules/y/big.bin", bytes: 6 << 20)               // no package.json → not a project
        try mk("Code/rs/Cargo.toml", bytes: 10); try mk("Code/rs/target/debug/app", bytes: 6 << 20)
        try mk("Code/rs/target/debug/nested/node_modules/z", bytes: 6 << 20)       // inside a build folder: never descended
        try mk(".npm/_cacache/data", bytes: 3 << 20)
        let found = DevJunkScanner.scan(home: h)
        XCTAssertEqual(Set(found.map(\.name)), ["web/node_modules", "rs/target", "npm Cache"])
        XCTAssertTrue(found.allSatisfy { $0.risk == .safe })
        XCTAssertEqual(found.first { $0.name == "npm Cache" }?.category, .packageCaches)
    }
}
