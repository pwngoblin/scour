import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ScourCore

@MainActor @Observable
final class UninstallerModel {
    enum SortOrder: String, CaseIterable { case name = "Name", size = "Size" }

    var apps: [InstalledApp] = []
    var sizes: [String: Int64] = [:]
    var loading = false
    var search = ""
    var sort: SortOrder = .name
    var selectedID: String?

    var related: [FoundItem] = []
    var relatedLaunchItems: [LaunchItem] = []
    var signature: SignInfo?
    var checked: Set<String> = []
    var resolving = false
    var banner: (text: String, error: Bool)?
    var working = false

    private var sizeTask: Task<Void, Never>?
    private var resolveTask: Task<Void, Never>?

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedID } }

    var visibleApps: [InstalledApp] {
        let f = search.trimmingCharacters(in: .whitespaces)
        let base = f.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(f) || $0.bundleID.localizedCaseInsensitiveContains(f)
        }
        switch sort {
        case .name: return base
        case .size: return base.sorted { (sizes[$0.id] ?? 0) > (sizes[$1.id] ?? 0) }
        }
    }

    var checkedItems: [FoundItem] { related.filter { checked.contains($0.id) } }
    var checkedBytes: Int64 { checkedItems.reduce(0) { $0 + $1.size } }

    func load() {
        guard !loading else { return }
        loading = true
        sizeTask?.cancel()
        Task {
            let list = await Task.detached(priority: .userInitiated) { AppCatalog.installed(includeSystem: false) }.value
            apps = list
            loading = false
            computeSizes()
        }
    }

    private func computeSizes() {
        let pending = apps.filter { sizes[$0.id] == nil }
        sizeTask = Task {
            await withTaskGroup(of: (String, Int64).self) { group in
                var it = pending.makeIterator()
                func next() -> InstalledApp? { it.next() }
                for _ in 0..<4 {
                    guard let a = next() else { break }
                    group.addTask { (a.id, DiskSize.allocated(a.url)) }
                }
                while let (id, size) = await group.next() {
                    if Task.isCancelled { group.cancelAll(); return }
                    sizes[id] = size
                    if let a = next() { group.addTask { (a.id, DiskSize.allocated(a.url)) } }
                }
            }
        }
    }

    func select(_ id: String?) {
        selectedID = id
        related = []; checked = []; signature = nil; relatedLaunchItems = []
        resolveTask?.cancel()
        guard let app = selectedApp else { return }
        resolving = true
        let others = apps.filter { $0.id != app.id }.map(\.bundleID)
        resolveTask = Task {
            let (items, launch, sig) = await Task.detached(priority: .userInitiated) { () -> ([FoundItem], [LaunchItem], SignInfo) in
                let entries = LibraryLocations.entries()
                let launch = LaunchItems.scan(withSignatures: false)
                // Also respect installed system apps so we never claim their files.
                let allOthers = others + AppCatalog.installed(includeSystem: true).filter(\.isSystem).map(\.bundleID)
                var items = Footprint.related(to: app, installedIDs: allOthers, entries: entries, launchItems: launch)
                for i in items.indices { items[i].size = DiskSize.allocated(items[i].url) }
                return (items, launch, CodeSign.inspect(app.url))
            }.value
            guard !Task.isCancelled, selectedID == app.id else { return }
            related = items
            relatedLaunchItems = launch.filter { li in items.contains { $0.url == li.plist } }
            signature = sig
            checked = Set(items.filter(\.selectedByDefault).map(\.id))
            resolving = false
        }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func selectApp(at url: URL) {
        if let a = apps.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            select(a.id)
        } else if let a = AppCatalog.load(url), !a.isSystem {
            apps.append(a)
            apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            computeSizes()
            select(a.id)
        } else {
            banner = ("That item isn't an app Scour can uninstall.", true)
        }
    }

    func performRemoval() {
        guard let app = selectedApp else { return }
        let items = checkedItems
        let removingBundle = items.contains { $0.kind == .application }
        working = true
        Task {
            if removingBundle, let err = await quit(app) {
                banner = (err, true); working = false; return
            }
            let plists = Set(items.map(\.url))
            let jobs = relatedLaunchItems.filter { plists.contains($0.plist) }
            let sizeMap = Dictionary(items.map { ($0.url, $0.size) }, uniquingKeysWith: { a, _ in a })
            let urls = items.map(\.url)
            let report = await Task.detached(priority: .userInitiated) { () -> Remover.Report in
                for j in jobs where j.loaded { _ = LaunchItems.unload(j) }
                return Remover.trash(urls, sizes: sizeMap)
            }.value
            working = false
            Usage.shared.record(.uninstaller, report)
            banner = (report.summary + (report.failed.first.map { " (\($0.reason))" } ?? ""), !report.failed.isEmpty)
            if report.removed.contains(where: { $0.standardizedFileURL == app.url.standardizedFileURL }) {
                apps.removeAll { $0.id == app.id }
                selectedID = nil; related = []; checked = []
            } else {
                select(app.id)
            }
        }
    }

    /// Politely quits the app; refuses to force-quit (unsaved work).
    private func quit(_ app: InstalledApp) async -> String? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        guard !running.isEmpty else { return nil }
        running.forEach { $0.terminate() }
        for _ in 0..<40 {
            if running.allSatisfy(\.isTerminated) { return nil }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return "\(app.name) is still running. Quit it (and save your work), then try again."
    }
}

struct UninstallerView: View {
    @Bindable var model: UninstallerModel
    @State private var confirm = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            FDABanner()
            if let b = model.banner {
                ResultBanner(text: b.text, isError: b.error) { model.banner = nil }
            }
            Divider()
            HSplitView {
                appList.frame(minWidth: 240, idealWidth: 300, maxWidth: 420)
                detail.frame(minWidth: 380, maxWidth: .infinity)
            }
        }
        .pane(subtitle: "Select an app to see every file it installed. Drop an app here to select it.") {
            ToolbarItemGroup(placement: .primaryAction) {
            Picker("Sort", selection: $model.sort) {
                ForEach(UninstallerModel.SortOrder.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented).frame(width: 140).labelsHidden()
            Button { model.load() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r")
            
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: "Search apps")
        .task { if model.apps.isEmpty { model.load() } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension == "app" else { return }
                Task { @MainActor in model.selectApp(at: url) }
            }
            return true
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(8).allowsHitTesting(false)
            }
        }
        .trashConfirmation(isPresented: $confirm, count: model.checkedItems.count, bytes: model.checkedBytes,
                           extra: model.selectedApp.map { "\($0.name) will be quit first if it is running." }) {
            model.performRemoval()
        }
    }

    private var appList: some View {
        Group {
            if model.loading && model.apps.isEmpty {
                ScanningView(title: "Finding apps…", detail: "")
            } else {
                List(model.visibleApps, selection: Binding(get: { model.selectedID }, set: { model.select($0) })) { app in
                    HStack(spacing: 10) {
                        FileIcon(url: app.url, size: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name).lineLimit(1)
                            Text(app.version.isEmpty ? app.bundleID : "Version \(app.version)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let s = model.sizes[app.id] {
                            Text(Fmt.bytes(s)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(app.id)
                    .contextMenu { RevealMenu(url: app.url) }
                }
                .listStyle(.sidebar)
                .overlay(alignment: .bottom) {
                    Text("\(model.visibleApps.count) apps").font(.caption).foregroundStyle(.secondary)
                        .padding(6).frame(maxWidth: .infinity).background(.bar)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let app = model.selectedApp {
            VStack(spacing: 0) {
                header(app)
                Divider()
                if model.resolving {
                    ScanningView(title: "Looking for related files…", detail: app.bundleID)
                } else {
                    List {
                        ForEach(groupedKinds, id: \.self) { kind in
                            let rows = model.related.filter { $0.kind == kind }
                            Section {
                                ForEach(rows) { item in
                                    FoundItemRow(item: item, isOn: Binding(
                                        get: { model.checked.contains(item.id) },
                                        set: { on in if on { model.checked.insert(item.id) } else { model.checked.remove(item.id) } }))
                                }
                            } header: {
                                HStack(spacing: 8) {
                                    TriStateCheckbox(state: state(of: rows)) { on in
                                        for r in rows { if on { model.checked.insert(r.id) } else { model.checked.remove(r.id) } }
                                    }
                                    Label(kind.rawValue, systemImage: kind.symbol)
                                    Spacer()
                                    Text(Fmt.bytes(rows.reduce(0) { $0 + $1.size })).monospacedDigit()
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                }
                ActionBar(selectedCount: model.checkedItems.count, selectedBytes: model.checkedBytes,
                          actionTitle: model.checkedItems.contains { $0.kind == .application } ? "Uninstall" : "Remove Files",
                          disabled: model.working || model.resolving, action: { confirm = true }) {
                    Menu("Select") {
                        Button("Everything") { model.checked = Set(model.related.map(\.id)) }
                        Button("Support Files Only (Keep App)") {
                            model.checked = Set(model.related.filter { $0.kind != .application }.map(\.id))
                        }
                        Divider()
                        Button("Nothing") { model.checked = [] }
                    }
                    .menuStyle(.button).fixedSize()
                    if model.working { ProgressView().controlSize(.small) }
                }
            }
        } else {
            ContentUnavailableView {
                Label("Select an App", systemImage: "app.dashed")
            } description: {
                Text("Pick an app on the left, or drop one from Finder, to see everything it installed.")
            }
        }
    }

    private func header(_ app: InstalledApp) -> some View {
        HStack(spacing: 16) {
            FileIcon(url: app.url, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title2.weight(.semibold))
                Text(app.version.isEmpty ? app.bundleID : "Version \(app.version) · \(app.bundleID)")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1)
                if let s = model.signature {
                    Label(s.label + (s.teamID.map { " · Team \($0)" } ?? ""),
                          systemImage: s.isTrustedPublisher ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(s.isTrustedPublisher ? Color.secondary : Color.orange)
                }
            }
            Spacer()
            if !model.resolving {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.bytes(model.related.reduce(0) { $0 + $1.size })).font(.title2.weight(.semibold).monospacedDigit())
                    Text("in \(model.related.count) item\(model.related.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(Metrics.page)
    }

    private func state(of rows: [FoundItem]) -> Bool? {
        let on = rows.filter { model.checked.contains($0.id) }.count
        return on == 0 ? false : (on == rows.count ? true : nil)
    }

    private var groupedKinds: [LibraryLocations.Kind] {
        LibraryLocations.Kind.allCases.filter { k in model.related.contains { $0.kind == k } }
    }
}
