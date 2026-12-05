import XCTest
@testable import ScourCore

final class ScannerTests: XCTestCase {
    func testSizesFoldingAndHardLinks() throws {
        let r = FileManager.default.temporaryDirectory.appendingPathComponent("scour-scan-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: r.appendingPathComponent("a/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: r.appendingPathComponent("empty"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: r) }
        let big = Data(repeating: 1, count: 3 << 20)
        try big.write(to: r.appendingPathComponent("a/deep/big.bin"))
        try big.write(to: r.appendingPathComponent("big2.bin"))
        try fm.linkItem(at: r.appendingPathComponent("big2.bin"), to: r.appendingPathComponent("a/link.bin"))   // hard link: counted once
        for i in 0..<20 { try Data(repeating: 2, count: 4096).write(to: r.appendingPathComponent("a/small\(i)")) }

        let old = Date(timeIntervalSince1970: 1_500_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: r.appendingPathComponent("big2.bin").path)
        let (root, st) = SpaceScanner().scan(root: r, minItemSize: 2 << 20) { _, _, _ in }
        XCTAssertEqual(st.unreadable, 0)
        XCTAssertEqual(root.fileCount, 22)                                   // 2 big + 20 small, link deduped
        XCTAssertGreaterThan(root.size, 6 << 20)
        XCTAssertLessThan(root.size, (6 << 20) + (1 << 20))
        XCTAssertEqual(root.children.map(\.name).sorted(), ["a", "big2.bin"])   // "empty" folded away
        let a = try XCTUnwrap(root.children.first { $0.name == "a" })
        XCTAssertEqual(root.children.first { $0.name == "big2.bin" }?.modified, 1_500_000_000)
        XCTAssertEqual(a.children[0].children[0].relativePath, "a/deep/big.bin")
        XCTAssertEqual(a.otherCount, 20)
        XCTAssertEqual(a.children.map(\.name), ["deep"])
        XCTAssertTrue(a.children[0].parent === a)
        XCTAssertEqual(a.children[0].children[0].url.lastPathComponent, "big.bin")
    }

    func testUnreadableCounted() {
        let (_, st) = SpaceScanner().scan(root: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"), minItemSize: 1 << 20) { _, _, _ in }
        XCTAssertEqual(st.unreadable, 1)
    }

    func testDuplicatesAndHistoryAndKinds() throws {
        let fm = FileManager.default
        let r = fm.temporaryDirectory.appendingPathComponent("scour-dup-\(UUID().uuidString)")
        try fm.createDirectory(at: r, withIntermediateDirectories: true); defer { try? fm.removeItem(at: r) }
        let a = Data(repeating: 7, count: 2 << 20); var b = a; b[b.count - 1] = 9          // same size and head, different tail
        try a.write(to: r.appendingPathComponent("a1.bin")); try a.write(to: r.appendingPathComponent("a2.bin"))
        try b.write(to: r.appendingPathComponent("b.bin")); try Data(repeating: 1, count: 100).write(to: r.appendingPathComponent("tiny"))
        let files = try fm.contentsOfDirectory(at: r, includingPropertiesForKeys: nil).map { ($0, Int64((try? Data(contentsOf: $0).count) ?? 0)) }
        let groups = DuplicateFinder.find(files)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(Set(groups[0].urls.map(\.lastPathComponent)), ["a1.bin", "a2.bin"])
        XCTAssertEqual(groups[0].wasted, 2 << 20)

        XCTAssertEqual(FileKind.of(name: "Movie.MOV"), .video); XCTAssertEqual(FileKind.of(name: "x.gguf"), .model)
        XCTAssertEqual(FileKind.of(name: ".bashrc"), .other); XCTAssertEqual(FileKind.of(name: "noext"), .other)

        let h = ScanHistory(url: r.appendingPathComponent("sub/history.json"))
        let (tree, _) = SpaceScanner().scan(root: r, minItemSize: 1) { _, _, _ in }
        h.save(tree, root: r.path)
        XCTAssertEqual(h.previous(for: r.path)?.total, tree.size)
        XCTAssertNil(h.previous(for: "/other"))
    }
}
