import SwiftUI
import AppKit
import ScourCore

@MainActor @Observable
final class SpaceModel {
    var root: FSNode?
    var current: FSNode?
    var scanning = false
    var progressItems = 0
    var progressBytes: Int64 = 0
    var progressPath = ""
    var unreadable = 0
    var checked: Set<UUID> = []
    var banner: (text: String, error: Bool)?
    var target: URL = URL(fileURLWithPath: NSHomeDirectory())
    var working = false
    var mode: Mode = .map
    var selected: UUID?
    var volume: VolumeSpace?
    var search = ""
    var kind: FileKind?
    var olderThanDays: Int?
    var previous: ScanSnapshot?
    var duplicates: [DuplicateGroup] = []
    var dupChecked: Set<URL> = []
    var findingDuplicates = false
    var duplicatesSearched = false
    var quickLook: URL?
    private var scanner: SpaceScanner?

    var checkedNodes: [FSNode] {
        guard let root else { return [] }
        var out: [FSNode] = []
        func walk(_ n: FSNode) {
            if checked.contains(n.id) { out.append(n); return }
            n.children.forEach(walk)
        }
        walk(root)
        return out
    }
    var checkedBytes: Int64 { checkedNodes.reduce(0) { $0 + $1.size } }

    enum Mode: String, CaseIterable, Identifiable { case map = "Folders", files = "Files", duplicates = "Duplicates"; var id: String { rawValue } }

    private var allFiles: [FSNode] {
        guard let root else { return [] }
        var out: [FSNode] = []
        func walk(_ n: FSNode) { for c in n.children { if c.isDirectory { walk(c) } else { out.append(c) } } }
        walk(root)
        return out
    }

    /// Biggest individual files anywhere under the scan root, after search / kind / age filters.
    var largestFiles: [FSNode] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let cutoff = olderThanDays.map { Int64(Date().timeIntervalSince1970) - Int64($0) * 86_400 }
        var out = allFiles.filter { f in
            (q.isEmpty || f.name.lowercased().contains(q)) && (kind == nil || f.kind == kind)
                && (cutoff == nil || (f.modified > 0 && f.modified < cutoff!))
        }
        out.sort { $0.size > $1.size }
        return Array(out.prefix(500))
    }

    /// Children of the current folder matching the search box.
    func visibleChildren(of n: FSNode) -> [FSNode] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? n.children : n.children.filter { $0.name.lowercased().contains(q) }
    }

    /// Growth since the previous scan of the same root (nil when unknown or negligible).
    func delta(_ n: FSNode) -> Int64? {
        guard let prev = previous, n.isDirectory else { return nil }
        let d = n.size - (prev.sizes[n.relativePath] ?? 0)
        return abs(d) >= 10 << 20 ? d : nil
    }

    func findDuplicates() {
        let files = allFiles.map { ($0.url, $0.size) }
        findingDuplicates = true; duplicates = []; dupChecked = []
        Task {
            let found = await Task.detached(priority: .userInitiated) { DuplicateFinder.find(files) }.value
            duplicates = found; findingDuplicates = false; duplicatesSearched = true
        }
    }

    /// Select every copy except the oldest one in each group (so one always survives).
    func selectExtraDuplicates() { dupChecked = Set(duplicates.flatMap { $0.urls.dropFirst() }) }
    var dupBytes: Int64 { duplicates.reduce(0) { sum, g in sum + g.size * Int64(g.urls.filter { dupChecked.contains($0) }.count) } }

    func removeDuplicates() {
        // Never remove every copy: keep the oldest if the user ticked the whole group.
        var urls: [URL] = []
        for g in duplicates {
            let picked = g.urls.filter { dupChecked.contains($0) }
            urls += picked.count == g.urls.count ? Array(picked.dropFirst()) : picked
        }
        working = true
        Task {
            let report = await Task.detached { Remover.trash(urls) }.value
            let gone = Set(report.removed.map(\.path))
            duplicates = duplicates.compactMap { g in
                let left = g.urls.filter { !gone.contains($0.standardizedFileURL.path) }
                return left.count > 1 ? DuplicateGroup(size: g.size, urls: left) : nil
            }
            dupChecked = []; working = false
            volume = Purgeable.space(of: target)
            Usage.shared.record(.spaceLens, report)
            banner = report.banner
        }
    }

    func toggle(_ n: FSNode) {
        if checked.contains(n.id) { checked.remove(n.id) } else { checked.insert(n.id) }
    }

    var breadcrumb: [FSNode] {
        var out: [FSNode] = []
        var n = current
        while let x = n { out.insert(x, at: 0); n = x.parent }
        return out
    }

    func scan(_ url: URL, minItemMB: Int) {
        guard !scanning else { return }
        target = url
        scanning = true; root = nil; current = nil; checked = []; banner = nil
        progressItems = 0; progressBytes = 0; selected = nil
        search = ""; kind = nil; olderThanDays = nil; duplicates = []; dupChecked = []; duplicatesSearched = false
        volume = Purgeable.space(of: url)
        let s = SpaceScanner(); scanner = s
        let minSize = Int64(max(1, minItemMB)) << 20
        Task {
            let (tree, stats) = await Task.detached(priority: .userInitiated) {
                s.scan(root: url, minItemSize: minSize) { n, b, p in
                    Task { @MainActor in self.progressItems = n; self.progressBytes = b; self.progressPath = p }
                }
            }.value
            let rootPath = url.standardizedFileURL.path
            previous = ScanHistory.shared.previous(for: rootPath)
            ScanHistory.shared.save(tree, root: rootPath)
            root = tree; current = tree; unreadable = stats.unreadable
            scanning = false; scanner = nil
            if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        }
    }

    /// Whole-disk scans can be shown as a real percentage: bytes seen vs bytes the volume reports as used.
    var progressFraction: Double? {
        guard target.path == "/", let v = volume else { return nil }
        let used = v.total - v.available
        return used > 0 ? Double(progressBytes) / Double(used) : nil
    }

    func cancel() { scanner?.cancel() }

    func open(_ n: FSNode) { if n.isDirectory && !n.children.isEmpty { current = n } }

    func remove() {
        let nodes = checkedNodes
        working = true
        Task {
            let sizes = Dictionary(nodes.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
            let report = await Task.detached { Remover.trash(nodes.map(\.url), sizes: sizes) }.value
            let removed = Set(report.removed.map(\.path))
            for n in nodes where removed.contains(n.url.standardizedFileURL.path) {
                if current.map({ isAncestor(n, of: $0) }) == true { current = n.parent }
                n.removeFromParent()
            }
            checked = []; selected = nil
            volume = Purgeable.space(of: target)
            working = false
            Usage.shared.record(.spaceLens, report)
            banner = report.banner
        }
    }

    private func isAncestor(_ a: FSNode, of b: FSNode) -> Bool {
        var n: FSNode? = b
        while let x = n { if x === a { return true }; n = x.parent }
        return false
    }
}
