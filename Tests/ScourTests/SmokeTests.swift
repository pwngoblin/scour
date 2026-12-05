import XCTest
import Foundation
@testable import ScourCore

final class SmokeTests: XCTestCase {
    func t<T>(_ n: String, _ f: () -> T) -> T { let s = Date(); let r = f(); print(String(format: "[SMOKE] %@: %.2fs", n, Date().timeIntervalSince(s))); return r }
    func testSmoke() throws {
        guard ProcessInfo.processInfo.environment["SCOUR_SMOKE"] == "1" else { throw XCTSkip("smoke off") }
        let apps = t("apps") { AppCatalog.installed(includeSystem: true) }
        let entries = t("entries") { LibraryLocations.entries() }
        let launch = t("launch") { LaunchItems.scan(withSignatures: true) }
        print("[SMOKE] apps=\(apps.count) entries=\(entries.count) launch=\(launch.count) loaded=\(launch.filter{$0.loaded}.count)")
        let ids = apps.map(\.bundleID)
        for name in ["Google Chrome", "Slack", "Visual Studio Code", "Spotify", "Discord", "Warp"] {
            guard let a = apps.first(where: { $0.name == name }) else { continue }
            let fp = Footprint.related(to: a, installedIDs: ids.filter { $0 != a.bundleID }, entries: entries, launchItems: launch)
            print("[SMOKE] footprint \(name): \(fp.count) items")
            for i in fp.prefix(12) { print("    \(i.confidence) \(i.kind.rawValue) \(i.url.path)") }
        }
        let lo = t("leftovers") { Leftovers.find(entries: entries, installedIDs: ids, launchItems: launch, isKnownToSystem: AppCatalog.launchServicesKnows) }
        print("[SMOKE] leftover groups=\(lo.count)")
        for g in lo { print("    \(g.identifier): " + g.items.map { "\($0.confidence)|\($0.url.lastPathComponent)" }.joined(separator: ", ")) }
        let sigs = SignatureDB.loadAll()
        let threats = t("malware quick") { MalwareScanner(families: sigs.db).scan(.init(deep: false)) { _, _ in } }
        print("[SMOKE] sigs=\(sigs.version) threats=\(threats.count)")
        for th in threats { print("    \(th.severity.label) \(th.title) — \(th.url.path)") }
        let models = t("ai models") { AIModelScanner.scan() }
        for m in models { print("    [AI] \(m.source.rawValue) \(m.name) \(m.size / 1_000_000)MB") }
        let dev = t("dev junk") { DevJunkScanner.scan() }
        for d in dev.prefix(12) { print("    [DEV] \(d.category.rawValue) \(d.name) \(d.size / 1_000_000)MB") }
        if case .items(let dk) = DockerScanner.scan() {
            print("[SMOKE] docker items=\(dk.count) " + Dictionary(grouping: dk, by: \.kind).map { "\($0.key.rawValue)=\($0.value.count)/\($0.value.reduce(0) { $0 + $1.size } / 1_000_000)MB" }.sorted().joined(separator: " "))
            for d in dk.prefix(4) { print("    [DOCKER] \(d.kind.rawValue) \(d.name) \(d.size / 1_000_000)MB inUse=\(d.inUse)") }
        } else { print("[SMOKE] docker not available") }
        let mcp = t("mcp") { MCPScanner.scan() }
        for m in mcp { print("    [MCP] \(m.client) \(m.name) removable=\(m.removable) env=\(m.envCount) :: \(m.command.prefix(70))") }
        for c in MCPScanner.runtimeCaches() { print("    [CACHE] \(c.name) \(c.size / 1_000_000)MB") }
        print("[SMOKE] purge space=\(String(describing: Purgeable.space())) snapshots=\(Purgeable.localSnapshots())")
        let (root, st) = t("space ~/Library") { SpaceScanner().scan(root: URL(fileURLWithPath: NSHomeDirectory() + "/Library"), minItemSize: 2 << 20) { _, _, _ in } }
        print("[SMOKE] space size=\(root.size / 1_000_000)MB items=\(st.items) unreadable=\(st.unreadable) top=" + root.children.sorted{$0.size>$1.size}.prefix(5).map{"\($0.name):\($0.size/1_000_000)MB"}.joined(separator: ","))
    }
}
