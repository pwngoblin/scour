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
        progressItems = 0; progressBytes = 0
        let s = SpaceScanner(); scanner = s
        let minSize = Int64(max(1, minItemMB)) << 20
        Task {
            let (tree, stats) = await Task.detached(priority: .userInitiated) {
                s.scan(root: url, minItemSize: minSize) { n, b, p in
                    Task { @MainActor in self.progressItems = n; self.progressBytes = b; self.progressPath = p }
                }
            }.value
            root = tree; current = tree; unreadable = stats.unreadable
            scanning = false; scanner = nil
        }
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
            checked = []
            working = false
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
            FeatureHeader(title: "Space Lens",
                          subtitle: "Scan any folder — or the whole disk — and see exactly what fills it.",
                          symbol: Pane.spaceLens.symbol, tint: Pane.spaceLens.tint) {
                Menu {
                    Button("Home Folder") { model.scan(URL(fileURLWithPath: NSHomeDirectory()), minItemMB: minItemMB) }
                    Button("Entire Disk (Macintosh HD)") { model.scan(URL(fileURLWithPath: "/"), minItemMB: minItemMB) }
                    Divider()
                    Button("Choose Folder…") { chooseFolder() }
                } label: {
                    Label("Scan", systemImage: "scope")
                } primaryAction: {
                    model.scan(model.target, minItemMB: minItemMB)
                }
                .menuStyle(.button).buttonStyle(.borderedProminent).fixedSize()
                .keyboardShortcut("r").disabled(model.scanning)
            }
            FDABanner()
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Divider()
            VStack(spacing: 0) { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .trashConfirmation(isPresented: $confirm, count: model.checkedNodes.count, bytes: model.checkedBytes) {
            model.remove()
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
                         detail: "\(model.progressItems.formatted()) items · \(Fmt.bytes(model.progressBytes)) · \(model.progressPath.abbreviatingHome)",
                         onCancel: model.cancel)
        } else if let current = model.current {
            VStack(spacing: 0) {
                breadcrumb.padding(.horizontal, 24).padding(.vertical, 10)
                HStack(spacing: 0) {
                    TreemapView(node: current, hovered: $hovered, checked: model.checked) { model.open($0) }
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    childList(current).frame(width: 360)
                }
                ActionBar(selectedCount: model.checkedNodes.count, selectedBytes: model.checkedBytes,
                          actionTitle: "Move to Trash", disabled: model.working, action: { confirm = true }) {
                    if model.unreadable > 0 {
                        Label("\(model.unreadable.formatted()) unreadable", systemImage: "lock")
                            .font(.callout).foregroundStyle(.secondary)
                            .help("Grant Full Disk Access to include protected folders.")
                    }
                    if model.working { ProgressView().controlSize(.small) }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Explore Your Storage", systemImage: Pane.spaceLens.symbol)
            } description: {
                Text("Builds a size map of a folder or your whole disk. Small items are grouped to keep memory low.")
            } actions: {
                HStack {
                    Button("Scan Home Folder") { model.scan(URL(fileURLWithPath: NSHomeDirectory()), minItemMB: minItemMB) }
                        .buttonStyle(.borderedProminent)
                    Button("Scan Entire Disk") { model.scan(URL(fileURLWithPath: "/"), minItemMB: minItemMB) }
                    Button("Choose Folder…") { chooseFolder() }
                }
                .fixedSize()
            }
        }
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(model.breadcrumb.enumerated()), id: \.element.id) { i, n in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                    Button(i == 0 ? n.name.abbreviatingHome : n.name) { model.current = n }
                        .buttonStyle(.borderless)
                        .fontWeight(n === model.current ? .semibold : .regular)
                }
                Spacer()
                Text(Fmt.bytes(model.current?.size ?? 0)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func childList(_ node: FSNode) -> some View {
        List {
            if node.parent != nil {
                Button { model.current = node.parent } label: {
                    Label("Back", systemImage: "chevron.backward")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.leftArrow, modifiers: .command)
            }
            ForEach(node.children) { c in
                HStack(spacing: 8) {
                    Toggle("", isOn: Binding(get: { model.checked.contains(c.id) },
                                             set: { if $0 { model.checked.insert(c.id) } else { model.checked.remove(c.id) } }))
                        .toggleStyle(.checkbox).labelsHidden()
                    FileIcon(url: c.url, size: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).lineLimit(1).truncationMode(.middle)
                        GeometryReader { g in
                            Capsule().fill(Color.indigo.opacity(0.6))
                                .frame(width: g.size.width * CGFloat(Double(c.size) / Double(max(node.size, 1))))
                        }
                        .frame(height: 3)
                    }
                    Spacer()
                    SizeText(bytes: c.size)
                    if c.isDirectory && !c.children.isEmpty {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
                .background(hovered == c.id ? Color.accentColor.opacity(0.08) : .clear)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.open(c) }
                .onHover { hovered = $0 ? c.id : (hovered == c.id ? nil : hovered) }
                .contextMenu {
                    if c.isDirectory { Button("Open") { model.open(c) } }
                    RevealMenu(url: c.url)
                }
            }
            if node.otherSize > 0 {
                HStack {
                    Image(systemName: "square.stack.3d.down.right").foregroundStyle(.secondary)
                    Text("\(node.otherCount.formatted()) smaller items").foregroundStyle(.secondary)
                    Spacer()
                    SizeText(bytes: node.otherSize)
                }
            }
        }
        .listStyle(.inset)
    }
}

struct TreemapView: View {
    let node: FSNode
    @Binding var hovered: UUID?
    let checked: Set<UUID>
    let open: (FSNode) -> Void

    private static let palette: [Color] = [.indigo, .blue, .teal, .purple, .cyan, .mint, .pink, .orange]

    var body: some View {
        GeometryReader { geo in
            let items = Array(node.children.prefix(80))
            let weights = items.map { Double($0.size) } + (node.otherSize > 0 ? [Double(node.otherSize)] : [])
            let rects = Treemap.layout(weights, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                    let r = rects[i].insetBy(dx: 1.5, dy: 1.5)
                    if r.width > 1 && r.height > 1 {
                        tile(c, color: Self.palette[i % Self.palette.count], rect: r)
                    }
                }
                if node.otherSize > 0, let r = rects.last?.insetBy(dx: 1.5, dy: 1.5), r.width > 1, r.height > 1 {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.secondary.opacity(0.15))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .help("\(node.otherCount) smaller items · \(Fmt.bytes(node.otherSize))")
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: node.id)
    }

    private func tile(_ c: FSNode, color: Color, rect r: CGRect) -> some View {
        let isHover = hovered == c.id
        let isChecked = checked.contains(c.id)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(color.opacity(isHover ? 0.85 : 0.6).gradient)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isChecked ? Color.red : Color.white.opacity(0.15), lineWidth: isChecked ? 2.5 : 1)
            if r.width > 70 && r.height > 34 {
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Text(Fmt.bytes(c.size)).font(.caption2.monospacedDigit()).opacity(0.85)
                }
                .foregroundStyle(.white).padding(6)
            }
        }
        .frame(width: r.width, height: r.height)
        .offset(x: r.minX, y: r.minY)
        .onHover { hovered = $0 ? c.id : (hovered == c.id ? nil : hovered) }
        .onTapGesture(count: 2) { open(c) }
        .help("\(c.name) · \(Fmt.bytes(c.size))")
    }
}
