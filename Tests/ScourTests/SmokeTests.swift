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
        print("[SMOKE] purge space=\(String(describing: Purgeable.space())) snapshots=\(Purgeable.localSnapshots())")
        let (root, st) = t("space ~/Library") { SpaceScanner().scan(root: URL(fileURLWithPath: NSHomeDirectory() + "/Library"), minItemSize: 2 << 20) { _, _, _ in } }
        print("[SMOKE] space size=\(root.size / 1_000_000)MB items=\(st.items) unreadable=\(st.unreadable) top=" + root.children.sorted{$0.size>$1.size}.prefix(5).map{"\($0.name):\($0.size/1_000_000)MB"}.joined(separator: ","))
    }
}
