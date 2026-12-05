import SwiftUI
import ScourCore

@MainActor @Observable
final class LeftoversModel {
    var groups: [LeftoverGroup] = []
    var checked: Set<String> = []
    var expanded: Set<String> = []
    var scanning = false
    var scanned = false
    var banner: (text: String, error: Bool)?
    var working = false

    var allItems: [FoundItem] { groups.flatMap(\.items) }
    var checkedItems: [FoundItem] { allItems.filter { checked.contains($0.id) } }
    var checkedBytes: Int64 { checkedItems.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { groups.reduce(0) { $0 + $1.totalSize } }

    func scan() {
        guard !scanning else { return }
        scanning = true; banner = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> [LeftoverGroup] in
                let installed = AppCatalog.installed(includeSystem: true).map(\.bundleID)
                let entries = LibraryLocations.entries()
                let launch = LaunchItems.scan(withSignatures: false)
                var groups = Leftovers.find(entries: entries, installedIDs: installed, launchItems: launch,
                                            isKnownToSystem: AppCatalog.launchServicesKnows)
                for g in groups.indices {
                    for i in groups[g].items.indices {
                        groups[g].items[i].size = DiskSize.allocated(groups[g].items[i].url)
                    }
                }
                return groups.sorted { $0.totalSize > $1.totalSize }
            }.value
            groups = result
            checked = Set(result.flatMap(\.items).filter(\.selectedByDefault).map(\.id))
            scanning = false; scanned = true
        }
    }

    func toggleGroup(_ g: LeftoverGroup, on: Bool) {
        for i in g.items { if on { checked.insert(i.id) } else { checked.remove(i.id) } }
    }

    func groupState(_ g: LeftoverGroup) -> Bool? {
        let n = g.items.filter { checked.contains($0.id) }.count
        return n == 0 ? false : (n == g.items.count ? true : nil)
    }

    func remove() {
        let items = checkedItems
        working = true
        Task {
            let sizes = Dictionary(items.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
            let report = await Task.detached { Remover.trash(items.map(\.url), sizes: sizes) }.value
            let removed = Set(report.removed.map(\.path))
            groups = groups.compactMap { g in
                var g = g
                g.items.removeAll { removed.contains($0.url.standardizedFileURL.path) || removed.contains($0.url.path) }
                return g.items.isEmpty ? nil : g
            }
            checked.subtract(removed)
            working = false
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
        }
    }
}

struct LeftoversView: View {
    @Bindable var model: LeftoversModel
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            FeatureHeader(title: "Leftovers",
                          subtitle: "Support files whose app is no longer on this Mac. Folders that may hold your data are not pre-selected.",
                          symbol: Pane.leftovers.symbol, tint: Pane.leftovers.tint) {
                Button { model.scan() } label: { Label(model.scanned ? "Rescan" : "Scan", systemImage: "magnifyingglass") }
                    .buttonStyle(.borderedProminent).keyboardShortcut("r").disabled(model.scanning)
            }
            FDABanner()
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Divider()
            VStack(spacing: 0) { content }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .trashConfirmation(isPresented: $confirm, count: model.checkedItems.count, bytes: model.checkedBytes) {
            model.remove()
        }
    }

    @ViewBuilder private var content: some View {
        if model.scanning {
            ScanningView(title: "Searching for leftovers…", detail: "Comparing Library folders with installed apps")
        } else if !model.scanned {
            ContentUnavailableView {
                Label("Find Leftovers", systemImage: Pane.leftovers.symbol)
            } description: {
                Text("Scour compares every bundle-identified item in your Library folders against the apps installed on this Mac.")
            } actions: {
                Button("Scan Now") { model.scan() }.buttonStyle(.borderedProminent)
            }
        } else if model.groups.isEmpty {
            ContentUnavailableView("No Leftovers Found", systemImage: "sparkles",
                                   description: Text("Nothing was left behind by removed apps."))
        } else {
            List {
                ForEach(model.groups) { g in
                    DisclosureGroup(isExpanded: Binding(
                        get: { model.expanded.contains(g.id) },
                        set: { if $0 { model.expanded.insert(g.id) } else { model.expanded.remove(g.id) } })) {
                        ForEach(g.items) { item in
                            FoundItemRow(item: item, isOn: Binding(
                                get: { model.checked.contains(item.id) },
                                set: { if $0 { model.checked.insert(item.id) } else { model.checked.remove(item.id) } }))
                        }
                    } label: {
                        HStack(spacing: 10) {
                            TriStateCheckbox(state: model.groupState(g)) { model.toggleGroup(g, on: $0) }
                            Image(systemName: "app.dashed").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(g.identifier).font(.body.weight(.medium))
                                Text("\(g.items.count) item\(g.items.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            SizeText(bytes: g.totalSize)
                        }
                    }
                }
            }
            .listStyle(.inset)
            ActionBar(selectedCount: model.checkedItems.count, selectedBytes: model.checkedBytes,
                      actionTitle: "Remove", disabled: model.working, action: { confirm = true }) {
                Text("Found \(Fmt.bytes(model.totalBytes)) in \(model.groups.count) groups")
                    .font(.callout).foregroundStyle(.secondary)
                if model.working { ProgressView().controlSize(.small) }
            }
        }
    }
}

struct TriStateCheckbox: View {
    let state: Bool?
    let set: (Bool) -> Void
    var body: some View {
        Button { set(state != true) } label: {
            Image(systemName: state == true ? "checkmark.square.fill" : state == nil ? "minus.square.fill" : "square")
                .foregroundStyle(state == false ? Color.secondary : Color.accentColor)
                .font(.system(size: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == true ? "Deselect all" : "Select all")
    }
}
