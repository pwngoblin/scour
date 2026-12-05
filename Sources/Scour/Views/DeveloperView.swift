import SwiftUI
import ScourCore

@MainActor @Observable
final class DevModel {
    var items: [DevJunk] = []
    var checked: Set<String> = []
    var scanning = false
    var scanned = false
    var banner: (text: String, error: Bool)?
    var docker: DockerScanner.Result = .unavailable
    var dockerChecked: Set<String> = []
    var dockerDisk: (url: URL, size: Int64)?

    var dockerItems: [DockerItem] { if case .items(let i) = docker { return i } else { return [] } }
    var dockerSelected: [DockerItem] { dockerItems.filter { dockerChecked.contains($0.id) } }

    var selected: [DevJunk] { items.filter { checked.contains($0.id) } }
    var selectedCount: Int { selected.count + dockerSelected.count }
    var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.size } + dockerSelected.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } + dockerItems.reduce(0) { $0 + $1.size } }

    func scan() {
        guard !scanning else { return }
        scanning = true; banner = nil
        Task {
            let (found, dk, disk) = await Task.detached(priority: .userInitiated) {
                (DevJunkScanner.scan(), DockerScanner.scan(), DockerScanner.diskImage)
            }.value
            items = found; docker = dk; dockerDisk = disk; dockerChecked = []   // Docker items are never pre-selected
            scanned = true; scanning = false
            checked = Set(found.filter { $0.risk == .safe && $0.category != .projects }.map(\.id))   // build folders are opt-in
        }
    }

    func remove() {
        let sel = selected, dsel = dockerSelected
        let sizes = Dictionary(uniqueKeysWithValues: sel.map { ($0.url, $0.size) })
        scanning = true
        Task {
            let (report, drep) = await Task.detached { (Remover.trash(sel.map(\.url), sizes: sizes), DockerScanner.remove(dsel)) }.value
            Usage.shared.record(.developer, bytes: report.bytes + drep.bytes, items: report.removed.count + drep.removed.count)
            var msg = report.summary
            if !dsel.isEmpty { msg += " Docker removed \(drep.removed.count) of \(dsel.count) (\(Fmt.bytes(drep.bytes)))." }
            if let e = drep.errors.first ?? report.failed.first?.reason { msg += " (\(e))" }
            banner = (msg, !report.failed.isEmpty || !drep.errors.isEmpty)
            scanning = false
            scan()
        }
    }
}

struct DeveloperView: View {
    @Bindable var model: DevModel
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            if model.scanning && !model.scanned {
                ScanningView(title: "Looking for developer data…", detail: "Caches, Xcode and project build folders")
            } else if !model.scanned {
                ContentUnavailableView {
                    Label("Developer Junk", systemImage: Pane.developer.symbol)
                } description: {
                    Text("Finds Xcode data, package-manager caches and build folders (node_modules, target, .build…) that tools regenerate.")
                } actions: { Button("Scan") { model.scan() }.buttonStyle(.borderedProminent).controlSize(.large) }
            } else if model.items.isEmpty && model.dockerItems.isEmpty && model.dockerDisk == nil {
                ContentUnavailableView("Nothing to Clean", systemImage: "checkmark.circle", description: Text("No large developer caches or build folders found."))
            } else {
                List {
                    dockerSection
                    ForEach(DevJunk.Category.allCases, id: \.self) { cat in
                        let rows = model.items.filter { $0.category == cat }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows) { row in DevRow(item: row, isOn: bind(row.id)) }
                            } header: {
                                HStack {
                                    Label(cat.rawValue, systemImage: cat.symbol)
                                    Spacer()
                                    Text(Fmt.bytes(rows.reduce(0) { $0 + $1.size })).monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                ActionBar(selectedCount: model.selectedCount, selectedBytes: model.selectedBytes, actionTitle: model.dockerSelected.isEmpty ? "Move to Trash" : "Remove",
                          disabled: model.scanning, action: { confirm = true }) {
                    Text("\(Fmt.bytes(model.totalBytes)) found").font(.callout).foregroundStyle(.secondary)
                    if model.scanning { ProgressView().controlSize(.small) }
                }
            }
        }
        .pane(subtitle: "Caches and build output your tools regenerate on demand.") {
            ToolbarItem(placement: .primaryAction) {
                Button { model.scan() } label: { Label(model.scanned ? "Rescan" : "Scan", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(model.scanning).help("Scan (⌘R)")
            }
        }
        .trashConfirmation(isPresented: $confirm, count: model.selectedCount, bytes: model.selectedBytes,
                           extra: confirmNote) { model.remove() }
    }

    private var confirmNote: String {
        var t = "Tools rebuild or re-download this data when they need it. Quit Xcode first."
        let d = model.dockerSelected
        if !d.isEmpty {
            t += "\n\nDocker items (\(d.count)) are removed by Docker itself, not moved to the Trash. This cannot be undone."
            if d.contains(where: { $0.kind == .volume }) { t += " Volumes can hold database contents." }
        }
        return t
    }

    @ViewBuilder private var dockerSection: some View {
        switch model.docker {
        case .unavailable:
            EmptyView()
        case .daemonDown(let why):
            Section {
                if let d = model.dockerDisk {
                    HStack {
                        Image(systemName: "externaldrive").foregroundStyle(.secondary).frame(width: Metrics.rowIcon)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Docker.raw (Docker Desktop disk image)")
                            Text("\(why) Start Docker Desktop and rescan to list images and volumes.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(); SizeText(bytes: d.size)
                    }
                    .contextMenu { RevealMenu(url: d.url) }
                } else {
                    Text(why).foregroundStyle(.secondary)
                }
            } header: { Label("Docker", systemImage: "shippingbox") }
        case .items(let list):
            ForEach(DockerItem.Kind.allCases, id: \.self) { k in
                let rows = list.filter { $0.kind == k }
                if !rows.isEmpty {
                    Section {
                        ForEach(rows) { r in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(get: { model.dockerChecked.contains(r.id) },
                                                         set: { if $0 { model.dockerChecked.insert(r.id) } else { model.dockerChecked.remove(r.id) } }))
                                    .toggleStyle(.checkbox).labelsHidden()
                                Image(systemName: k.symbol).foregroundStyle(.secondary).frame(width: Metrics.rowIcon)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(r.name).lineLimit(1).truncationMode(.middle)
                                        if r.inUse { Tag(text: "In use", color: .green) }
                                        if k == .volume && !r.inUse { Tag(text: "May hold data", color: .orange) }
                                    }
                                    Text(r.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(); SizeText(bytes: r.size)
                            }
                        }
                    } header: {
                        HStack { Label("Docker · \(k.rawValue)", systemImage: "shippingbox"); Spacer()
                            Text(Fmt.bytes(rows.reduce(0) { $0 + $1.size })).monospacedDigit() }
                    }
                }
            }
        }
    }

    private func bind(_ id: String) -> Binding<Bool> {
        Binding(get: { model.checked.contains(id) }, set: { if $0 { model.checked.insert(id) } else { model.checked.remove(id) } })
    }
}

private struct DevRow: View {
    let item: DevJunk
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
            FileIcon(url: item.url, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    if item.risk == .review { Tag(text: "Review", color: .orange) }
                }
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if let d = item.modified, item.category == .projects {
                Text(d.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
            }
            SizeText(bytes: item.size)
        }
        .contextMenu { RevealMenu(url: item.url) }
    }
}
