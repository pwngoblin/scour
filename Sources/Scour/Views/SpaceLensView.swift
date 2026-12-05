import SwiftUI
import AppKit
import QuickLook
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
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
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
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
        }
    }

    private func isAncestor(_ a: FSNode, of b: FSNode) -> Bool {
        var n: FSNode? = b
        while let x = n { if x === a { return true }; n = x.parent }
        return false
    }
}

struct SpaceLensView: View {
    @Bindable var model: SpaceModel
    @AppStorage("space.minItemMB") private var minItemMB = 2
    @State private var confirm = false
    @State private var hovered: UUID?

    var body: some View {
        VStack(spacing: 0) {
            FDABanner()
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Filter by name")
        .quickLookPreview($model.quickLook)
        .pane(subtitle: "See exactly what fills your disk, then send it to the Trash.") {
            ToolbarItemGroup(placement: .primaryAction) {
            HStack(spacing: 10) {
                if model.current != nil && !model.scanning {
                    Picker("View", selection: $model.mode) {
                        ForEach(SpaceModel.Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Menu {
                    Button("Home Folder") { model.scan(URL(fileURLWithPath: NSHomeDirectory()), minItemMB: minItemMB) }
                    Button("Entire Disk (Macintosh HD)") { model.scan(URL(fileURLWithPath: "/"), minItemMB: minItemMB) }
                    Divider()
                    Button("Choose Folder…") { chooseFolder() }
                } label: {
                    Label(model.root == nil ? "Scan" : "Rescan", systemImage: "scope")
                } primaryAction: {
                    model.scan(model.target, minItemMB: minItemMB)
                }
                .menuStyle(.button).buttonStyle(.borderedProminent).fixedSize()
                .keyboardShortcut("r").disabled(model.scanning)
            }
            
            }
        }
        .trashConfirmation(isPresented: $confirm,
                           count: model.mode == .duplicates ? model.dupChecked.count : model.checkedNodes.count,
                           bytes: model.mode == .duplicates ? model.dupBytes : model.checkedBytes) {
            if model.mode == .duplicates { model.removeDuplicates() } else { model.remove() }
        }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = "Scan"
        if p.runModal() == .OK, let u = p.url { model.scan(u, minItemMB: minItemMB) }
    }

    @ViewBuilder private var content: some View {
        if model.scanning {
            ScanningView(title: "Scanning \(model.target.path.abbreviatingHome)…",
                         detail: "\(Fmt.bytes(model.progressBytes)) · \(model.progressItems.formatted()) items · \(model.progressPath.abbreviatingHome)",
                         fraction: model.progressFraction,
                         onCancel: model.cancel)
            Text("You can switch to another tab. The scan keeps running.").font(.caption).foregroundStyle(.tertiary).padding(.bottom, 16)
        } else if let current = model.current, let root = model.root {
            VStack(spacing: 0) {
                CoverageStrip(root: root, volume: model.volume, scanningRoot: model.target.path == "/",
                              unreadable: model.unreadable)
                    .padding(.horizontal, Metrics.page).padding(.bottom, 10)
                breadcrumb.padding(.horizontal, Metrics.page).padding(.bottom, 8)
                switch model.mode {
                case .map:
                    HStack(spacing: 0) {
                        TreemapView(node: current, hovered: $hovered, checked: model.checked,
                                    selected: model.selected,
                                    select: { model.selected = $0.id }, open: { model.open($0) })
                            .padding(.leading, Metrics.page).padding(.trailing, 12).padding(.bottom, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        childList(current).frame(minWidth: 340, idealWidth: 380, maxWidth: 420)
                    }
                case .files:
                    filterBar.padding(.horizontal, Metrics.page).padding(.bottom, 6)
                    fileList(root)
                case .duplicates:
                    duplicatesView
                }
                if model.mode == .duplicates {
                    ActionBar(selectedCount: model.dupChecked.count, selectedBytes: model.dupBytes,
                              actionTitle: "Move to Trash", disabled: model.working, action: { confirm = true }) {
                        Button("Select Extra Copies") { model.selectExtraDuplicates() }.disabled(model.duplicates.isEmpty)
                        Button("Clear") { model.dupChecked = [] }.disabled(model.dupChecked.isEmpty)
                        if model.working { ProgressView().controlSize(.small) }
                    }
                } else {
                    ActionBar(selectedCount: model.checkedNodes.count, selectedBytes: model.checkedBytes,
                              actionTitle: "Move to Trash", disabled: model.working, action: { confirm = true }) {
                        if model.working { ProgressView().controlSize(.small) }
                        Button("Clear Selection") { model.checked = [] }.disabled(model.checked.isEmpty)
                    }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Explore Your Storage", systemImage: Pane.spaceLens.symbol)
            } description: {
                Text("Maps a folder or your whole disk by real size on disk. Click a block to inspect it, double-click to go inside, tick items to remove.")
            } actions: {
                HStack {
                    Button("Scan Home Folder") { model.scan(URL(fileURLWithPath: NSHomeDirectory()), minItemMB: minItemMB) }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Scan Entire Disk") { model.scan(URL(fileURLWithPath: "/"), minItemMB: minItemMB) }.controlSize(.large)
                    Button("Choose Folder…") { chooseFolder() }.controlSize(.large)
                }
                .fixedSize()
            }
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 4) {
            Button { if let p = model.current?.parent { model.current = p } } label: { Image(systemName: "chevron.backward") }
                .buttonStyle(.borderless).disabled(model.current?.parent == nil)
                .keyboardShortcut(.leftArrow, modifiers: .command)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(model.breadcrumb.enumerated()), id: \.element.id) { i, n in
                        if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                        Button(i == 0 ? n.name.abbreviatingHome : n.name) { model.current = n }
                            .buttonStyle(.borderless)
                            .fontWeight(n === model.current ? .semibold : .regular)
                            .foregroundStyle(n === model.current ? .primary : .secondary)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(Fmt.bytes(model.current?.size ?? 0)).font(.callout.weight(.medium).monospacedDigit())
        }
    }

    private func childList(_ node: FSNode) -> some View {
        List {
            ForEach(model.visibleChildren(of: node)) { c in
                SpaceRow(node: c, parentSize: node.size, delta: model.delta(c), checked: model.checked.contains(c.id),
                         highlighted: hovered == c.id || model.selected == c.id, showPath: false,
                         toggle: { model.toggle(c) }, open: { _ in model.open(c) })
                    .onTapGesture { model.selected = c.id }
                    .onHover { hovered = $0 ? c.id : (hovered == c.id ? nil : hovered) }
                    .listRowSeparator(.hidden)
            }
            if node.otherSize > 0 {
                HStack {
                    Image(systemName: "square.stack.3d.down.right").foregroundStyle(.secondary).frame(width: 18)
                    Text("\(node.otherCount.formatted()) smaller items").foregroundStyle(.secondary)
                    Spacer()
                    SizeText(bytes: node.otherSize)
                }
                .padding(.leading, 26)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            Picker("Type", selection: $model.kind) {
                Text("All Types").tag(FileKind?.none)
                Divider()
                ForEach(FileKind.allCases, id: \.self) { Label($0.rawValue, systemImage: $0.symbol).tag(FileKind?.some($0)) }
            }.fixedSize()
            Picker("Not modified for", selection: $model.olderThanDays) {
                Text("Any Age").tag(Int?.none)
                Divider()
                Text("3+ months").tag(Int?.some(90)); Text("1+ year").tag(Int?.some(365)); Text("2+ years").tag(Int?.some(730))
            }.fixedSize()
            Spacer()
            Text("\(model.largestFiles.count.formatted()) files · Space bar for Quick Look")
                .font(.caption).foregroundStyle(.secondary)
        }
        .labelsHidden()
    }

    @ViewBuilder private var duplicatesView: some View {
        if model.findingDuplicates {
            ScanningView(title: "Comparing file contents…", detail: "Hashing files of identical size")
        } else if !model.duplicatesSearched {
            ContentUnavailableView {
                Label("Find Duplicate Files", systemImage: "square.on.square")
            } description: {
                Text("Compares files of at least \(minItemMB) MB by content (SHA-256). One copy in each group always stays.")
            } actions: { Button("Find Duplicates") { model.findDuplicates() }.buttonStyle(.borderedProminent) }
        } else if model.duplicates.isEmpty {
            ContentUnavailableView("No Duplicates", systemImage: "checkmark.circle", description: Text("No identical large files in this scan."))
        } else {
            List {
                Section {
                    ForEach(model.duplicates) { g in
                        DisclosureGroup {
                            ForEach(Array(g.urls.enumerated()), id: \.element) { i, u in
                                HStack(spacing: 10) {
                                    Toggle("", isOn: Binding(get: { model.dupChecked.contains(u) },
                                                             set: { if $0 { model.dupChecked.insert(u) } else { model.dupChecked.remove(u) } }))
                                        .toggleStyle(.checkbox).labelsHidden()
                                    FileIcon(url: u, size: 16)
                                    Text(u.path.abbreviatingHome).lineLimit(1).truncationMode(.head)
                                    if i == 0 { Tag(text: "Oldest", color: .gray) }
                                    Spacer()
                                }
                                .contextMenu { RevealMenu(url: u) }
                            }
                        } label: {
                            HStack {
                                FileIcon(url: g.urls[0], size: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(g.urls[0].lastPathComponent).lineLimit(1)
                                    Text("\(g.urls.count) copies · \(Fmt.bytes(g.size)) each").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Fmt.bytes(g.wasted)) wasted").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("\(model.duplicates.count) groups · \(Fmt.bytes(model.duplicates.reduce(0) { $0 + $1.wasted })) reclaimable")
                }
            }
            .listStyle(.inset)
        }
    }

    private func fileList(_ root: FSNode) -> some View {
        let files = model.largestFiles
        return List {
            ForEach(files) { c in
                SpaceRow(node: c, parentSize: root.size, checked: model.checked.contains(c.id),
                         highlighted: model.selected == c.id, showPath: true,
                         toggle: { model.toggle(c) }, open: { _ in }, quickLook: { model.quickLook = $0 })
                    .onTapGesture { model.selected = c.id }
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onKeyPress(.space) {
            guard let id = model.selected, let n = files.first(where: { $0.id == id }) else { return .ignored }
            model.quickLook = n.url; return .handled
        }
        .overlay { if files.isEmpty { ContentUnavailableView("No large files", systemImage: "doc") } }
    }
}

/// Row used by both the folder list and the largest-files list.
private struct SpaceRow: View {
    let node: FSNode
    let parentSize: Int64
    var delta: Int64? = nil
    let checked: Bool
    let highlighted: Bool
    let showPath: Bool
    let toggle: () -> Void
    let open: (FSNode) -> Void
    var quickLook: (URL) -> Void = { _ in }

    var body: some View {
        let frac = Double(node.size) / Double(max(parentSize, 1))
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { checked }, set: { _ in toggle() }))
                .toggleStyle(.checkbox).labelsHidden()
            FileIcon(url: node.url, size: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(node.name).lineLimit(1).truncationMode(.middle)
                if showPath {
                    Text(node.url.deletingLastPathComponent().path.abbreviatingHome)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
                GeometryReader { g in
                    Capsule().fill(.quaternary)
                    Capsule().fill(checked ? Color.red : Color.accentColor)
                        .frame(width: max(2, g.size.width * CGFloat(min(1, frac))))
                }
                .frame(height: 3)
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.bytes(node.size)).font(.callout.monospacedDigit())
                if let d = delta {
                    Text((d > 0 ? "▲ " : "▼ ") + Fmt.bytes(abs(d))).font(.caption2.monospacedDigit())
                        .foregroundStyle(d > 0 ? Color.orange : Color.green)
                        .help("Change since your last scan of this folder")
                } else {
                    Text(frac < 0.001 ? "<0.1%" : frac.formatted(.percent.precision(.fractionLength(frac < 0.1 ? 1 : 0))))
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 60, alignment: .trailing)
            if node.isDirectory && !node.children.isEmpty {
                Button { open(node) } label: { Image(systemName: "chevron.right").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Open")
            } else {
                Color.clear.frame(width: 10)
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 8)
        .background(highlighted ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(node) }
        .draggable(node.url)
        .contextMenu {
            if node.isDirectory && !node.children.isEmpty { Button("Open") { open(node) } }
            if !node.isDirectory { Button("Quick Look") { quickLook(node.url) } }
            Button(checked ? "Deselect" : "Select for Trash") { toggle() }
            Divider()
            RevealMenu(url: node.url)
        }
    }
}

/// Explains what the scan did and did not account for, so numbers can be compared with System Settings.
private struct CoverageStrip: View {
    let root: FSNode
    let volume: VolumeSpace?
    let scanningRoot: Bool
    let unreadable: Int

    var body: some View {
        HStack(spacing: 18) {
            stat("Mapped", Fmt.bytes(root.size), .accentColor)
            if let v = volume, scanningRoot {
                let used = v.total - v.availableImportant
                stat("Disk used", Fmt.bytes(used), .secondary)
                let gap = used - root.size
                if gap > (1 << 30) {
                    stat("Not visible", Fmt.bytes(gap), .orange)
                        .help("Space in use that the scan could not see: folders blocked without Full Disk Access, APFS snapshots, VM/sleep files, other users' data.")
                }
            }
            if unreadable > 0 {
                Label("\(unreadable.formatted()) folders unreadable", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .help("Grant Full Disk Access (Settings → Privacy & Security) to include them.")
            }
            Spacer()
            Text("Sizes are real space on disk. Items under the grouping size are bundled as “smaller items”.")
                .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
        }
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium).monospacedDigit())
        }
    }
}

// MARK: - Treemap

struct TreemapView: View {
    let node: FSNode
    @Binding var hovered: UUID?
    let checked: Set<UUID>
    let selected: UUID?
    let select: (FSNode) -> Void
    let open: (FSNode) -> Void

    private static let hues: [Double] = [0.60, 0.50, 0.75, 0.38, 0.92, 0.08, 0.14, 0.66, 0.44, 0.83]

    var body: some View {
        GeometryReader { geo in
            let items = Array(node.children.prefix(60))
            let weights = items.map { Double($0.size) } + (node.otherSize > 0 ? [Double(node.otherSize)] : [])
            let rects = Treemap.layout(weights, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 2 && r.height > 2 {
                        tile(c, hue: Self.hues[i % Self.hues.count], rect: r)
                    }
                }
                if node.otherSize > 0, let r = rects.last?.insetBy(dx: 1.5, dy: 1.5), r.width > 2, r.height > 2 {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.quaternary.opacity(0.6))
                        .overlay(alignment: .topLeading) {
                            if r.width > 80 && r.height > 36 {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(node.otherCount.formatted()) smaller items").font(.caption.weight(.medium))
                                    Text(Fmt.bytes(node.otherSize)).font(.caption2.monospacedDigit())
                                }
                                .foregroundStyle(.secondary).padding(8)
                            }
                        }
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: node.id)
    }

    private func fill(_ hue: Double, depth: Int, lit: Bool) -> Color {
        Color(hue: hue, saturation: depth == 0 ? 0.55 : 0.42, brightness: (depth == 0 ? 0.62 : 0.74) + (lit ? 0.12 : 0))
    }

    private func tile(_ c: FSNode, hue: Double, rect r: CGRect) -> some View {
        let isHover = hovered == c.id
        let isChecked = checked.contains(c.id)
        let isSel = selected == c.id
        let showLabel = r.width > 64 && r.height > 34
        // Peek one level into big folders so large nested items are visible without drilling.
        let nested = c.isDirectory && r.width > 150 && r.height > 110 && !c.children.isEmpty
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(fill(hue, depth: 0, lit: isHover))
            if nested {
                let inner = CGRect(x: 5, y: 40, width: r.width - 10, height: r.height - 45)
                let kids = Array(c.children.prefix(14))
                let rs = Treemap.layout(kids.map { Double($0.size) }, in: inner)
                ForEach(Array(kids.enumerated()), id: \.element.id) { k, kid in
                    let kr = rs[k].insetBy(dx: 1, dy: 1)
                    if kr.width > 2 && kr.height > 2 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill(hue, depth: 1, lit: false).opacity(checked.contains(kid.id) ? 1 : 0.85))
                            .overlay(alignment: .topLeading) {
                                if kr.width > 56 && kr.height > 20 {
                                    Text(kid.name).font(.system(size: 10, weight: .medium)).lineLimit(1)
                                        .foregroundStyle(.white.opacity(0.92)).padding(.horizontal, 4).padding(.top, 3)
                                }
                            }
                            .frame(width: kr.width, height: kr.height)
                            .offset(x: kr.minX, y: kr.minY)
                            .help("\(kid.name) · \(Fmt.bytes(kid.size))")
                    }
                }
            }
            if showLabel {
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(Fmt.bytes(c.size)).font(.system(size: 11).monospacedDigit()).opacity(0.85)
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                .padding(8)
            }
            if isChecked {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.red.opacity(0.28))
                Image(systemName: "trash.fill").font(.caption).foregroundStyle(.white).padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isChecked ? Color.red : (isSel ? Color.white : Color.white.opacity(0.12)),
                              lineWidth: isChecked || isSel ? 2.5 : 1)
        }
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .offset(x: r.minX, y: r.minY)
        .onHover { hovered = $0 ? c.id : (hovered == c.id ? nil : hovered) }
        .onTapGesture(count: 2) { open(c) }
        .onTapGesture { select(c) }
        .contextMenu { RevealMenu(url: c.url) }
        .help("\(c.name) · \(Fmt.bytes(c.size))")
    }
}
