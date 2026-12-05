import XCTest
@testable import ScourCore

final class DockerTests: XCTestCase {
    func testParsesImagesContainersVolumesBuildCache() {
        let json = #"""
        {"Images":[{"ID":"abcdef123456","Repository":"postgres","Tag":"16","UniqueSize":"412MB","Containers":"1"},
                   {"ID":"1234567890ab","Repository":"<none>","Tag":"<none>","Size":"1.2GB","Containers":"0"}],
         "Containers":[{"ID":"aaaaaaaaaaaa","Names":"web","Image":"nginx","State":"exited","Size":"0B (virtual 190MB)"},
                       {"ID":"bbbbbbbbbbbb","Names":"db","Image":"postgres","State":"running"}],
         "Volumes":[{"Name":"pgdata","Links":"0","Size":"2.5GB"},{"Name":"bad name; rm -rf /","Links":"0","Size":"1GB"}],
         "BuildCache":[{"ID":"x","InUse":false,"Size":"300MB"},{"ID":"y","InUse":true,"Size":"900MB"},{"ID":"z","InUse":"false","Shared":"true","Size":"700MB"}]}
        """#
        let items = DockerScanner.parse(json)
        XCTAssertEqual(items.first { $0.kind == .image && $0.name.hasPrefix("postgres") }?.size, 412_000_000)
        XCTAssertEqual(items.first { $0.kind == .image && $0.ref == "1234567890ab" }?.name, "<untagged> 1234567890ab")
        XCTAssertEqual(items.filter { $0.kind == .container }.map(\.name), ["web"])          // running container excluded
        XCTAssertEqual(items.filter { $0.kind == .volume }.map(\.ref), ["pgdata"])           // unsafe name rejected
        XCTAssertEqual(items.first { $0.kind == .buildCache }?.size, 300_000_000)             // in-use cache excluded
        XCTAssertTrue(items.first { $0.name.hasPrefix("postgres") }!.inUse)
    }
    func testByteParsing() {
        XCTAssertEqual(DockerScanner.bytes("1.5 GB"), 1_500_000_000); XCTAssertEqual(DockerScanner.bytes("0B (virtual 5GB)"), 0)
        XCTAssertEqual(DockerScanner.bytes(Int(42)), 42); XCTAssertNil(DockerScanner.bytes("n/a"))
    }
    func testRejectsBadIdentifiers() {
        XCTAssertFalse(DockerScanner.isValidID("--all")); XCTAssertFalse(DockerScanner.isValidID("abc"))
        XCTAssertTrue(DockerScanner.isValidID("abcdef123456")); XCTAssertFalse(DockerScanner.isValidVolumeName("-v"))
    }
}
