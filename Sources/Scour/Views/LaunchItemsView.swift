import SwiftUI
import ScourCore

@MainActor @Observable
final class LaunchModel {
    enum Filter: String, CaseIterable { case all = "All", flagged = "Flagged", broken = "Broken" }
    var items: [LaunchItem] = []
    var scanning = false
    var scanned = false
    var filter: Filter = .all
    var search = ""
    var selection: Set<String> = []
    var banner: (text: String, error: Bool)?

    func isBroken(_ i: LaunchItem) -> Bool { i.parseError || (i.program != nil && !i.programExists) }
    func isFlagged(_ i: LaunchItem) -> Bool {
        isBroken(i) || !(i.signature?.isTrustedPublisher ?? false) || !MalwareScanner.evaluate(i, families: []).isEmpty
    }

    var visible: [LaunchItem] {
        items.filter { i in
            switch filter {
            case .all: true
            case .flagged: isFlagged(i)
            case .broken: isBroken(i)
            }
        }.filter { search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || ($0.program ?? "").localizedCaseInsensitiveContains(search) }
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        Task {
            items = await Task.detached(priority: .userInitiated) { LaunchItems.scan(withSignatures: true) }.value
            selection = selection.filter { id in items.contains { $0.id == id } }
            scanning = false; scanned = true
        }
    }

    func unload(_ ids: Set<String>) {
        let targets = items.filter { ids.contains($0.id) && $0.loaded }
        Task {
            let ok = await Task.detached { targets.map(LaunchItems.unload) }.value
            let n = ok.filter { $0 }.count
            banner = ("Stopped \(n) of \(targets.count) job\(targets.count == 1 ? "" : "s") for this session."
                      + (n < targets.count ? " System daemons need an administrator; remove them instead." : ""), n < targets.count)
            scan()
        }
    }

    func remove(_ ids: Set<String>) {
        let targets = items.filter { ids.contains($0.id) }
        Task {
            let report = await Task.detached { LaunchItems.remove(targets) }.value
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
            selection = []
            scan()
        }
    }
}

struct LaunchItemsView: View {
    @Bindable var model: LaunchModel
    @State private var confirmRemove = false

    var body: some View {
        VStack(spacing: 0) {
            FeatureHeader(title: "Launch Agents",
                          subtitle: "Jobs that start at login or boot. Disable anything you don't recognize.",
                          symbol: Pane.launchItems.symbol, tint: Pane.launchItems.tint) {
                Picker("Filter", selection: $model.filter) {
                    ForEach(LaunchModel.Filter.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { model.scan() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Rescan (⌘R)")
                    .keyboardShortcut("r").disabled(model.scanning)
            }
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Divider()
            if model.scanning && model.items.isEmpty {
                ScanningView(title: "Reading launchd configuration…", detail: "")
            } else if model.scanned && model.visible.isEmpty {
                ContentUnavailableView("Nothing Here", systemImage: "bolt.slash",
                                       description: Text(model.filter == .all ? "No third-party launch items found." : "No items match this filter."))
            } else {
                table
                ActionBar(selectedCount: model.selection.count, selectedBytes: 0, actionTitle: "Remove",
                          action: { confirmRemove = true }) {
                    Button("Stop for This Session") { model.unload(model.selection) }
                        .disabled(model.selection.isEmpty)
                        .help("launchctl bootout — the item starts again at next login unless removed.")
                    Text("\(model.items.count) items · \(model.items.filter(\.loaded).count) running")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Filter by label or path")
        .task { if !model.scanned { model.scan() } }
        .confirmationDialog("Remove \(model.selection.count) launch item\(model.selection.count == 1 ? "" : "s")?",
                            isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Stop and Move to Trash", role: .destructive) { model.remove(model.selection) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The job is stopped and its .plist moved to the Trash; the program it launched is left in place. System daemons keep running until you restart.")
        }
    }

    private var table: some View {
        Table(model.visible, selection: $model.selection) {
            TableColumn("") { (i: LaunchItem) in
                Circle().fill(i.loaded ? Color.green : Color.secondary.opacity(0.35)).frame(width: 8, height: 8)
                    .help(i.loaded ? "Running / loaded" : "Not loaded")
            }
            .width(14)
            TableColumn("Label") { (i: LaunchItem) in
                VStack(alignment: .leading, spacing: 1) {
                    Text(i.label).lineLimit(1)
                    Text(i.domain.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                .contextMenu { RevealMenu(url: i.plist) }
            }
            .width(min: 150, ideal: 210)
            TableColumn("Program") { (i: LaunchItem) in
                HStack(spacing: 4) {
                    if model.isBroken(i) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            .help(i.parseError ? "Unreadable plist" : "Program is missing — leftover from an uninstalled app")
                    }
                    Text((i.program ?? "—").abbreviatingHome).font(.callout.monospaced())
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(model.isBroken(i) ? .secondary : .primary)
                }
            }
            .width(min: 140, ideal: 200)
            TableColumn("Signature") { (i: LaunchItem) in
                if let s = i.signature {
                    Text(s.label).font(.caption).foregroundStyle(s.isTrustedPublisher ? Color.secondary : Color.orange)
                } else { Text("—").foregroundStyle(.tertiary) }
            }
            .width(min: 100, ideal: 120)
            TableColumn("Starts") { (i: LaunchItem) in
                Text([i.runAtLoad ? "At load" : nil, i.keepAlive ? "Kept alive" : nil].compactMap { $0 }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
        }
    }
}
