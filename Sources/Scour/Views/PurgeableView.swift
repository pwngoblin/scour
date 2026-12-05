import SwiftUI
import ScourCore

@MainActor @Observable
final class PurgeModel {
    var space: VolumeSpace?
    var snapshots: [String] = []
    var busy: String?
    var banner: (text: String, error: Bool)?
    var selectedSnapshots: Set<String> = []
    var written: Int64 = 0
    var purgeableLeft: Int64 = 0
    private var balloon: Purgeable.Balloon?

    func refresh() {
        Task {
            let (s, snaps) = await Task.detached { (Purgeable.space(), Purgeable.localSnapshots()) }.value
            space = s; snapshots = snaps; selectedSnapshots.formIntersection(snaps)
        }
    }

    func deleteSnapshots() {
        let list = snapshots.filter { selectedSnapshots.contains($0) }
        busy = "Deleting local snapshots…"
        Task {
            let errors = await Task.detached { list.compactMap { Purgeable.deleteSnapshot($0) } }.value
            busy = nil
            let before = space?.available ?? 0
            refresh()
            try? await Task.sleep(for: .seconds(1))
            let gained = (space?.available ?? before) - before
            if errors.isEmpty {
                banner = ("Deleted \(list.count) local snapshot\(list.count == 1 ? "" : "s")." + (gained > 0 ? " Freed \(Fmt.bytes(gained))." : ""), false)
            } else {
                banner = ("Some snapshots could not be deleted: \(errors.first!). Try “Ask macOS to Purge” instead.", true)
            }
        }
    }

    func thin() {
        let amount = max(space?.purgeable ?? 0, 1 << 30) * 2
        busy = "Asking macOS to release purgeable space…"
        let before = Purgeable.rawFree(NSHomeDirectory()) ?? 0
        Task {
            let err = await Task.detached { Purgeable.thin(bytes: amount) }.value
            busy = nil
            let after = Purgeable.rawFree(NSHomeDirectory()) ?? before
            refresh()
            if let err { banner = ("macOS refused the request: \(err)", true) }
            else { Usage.shared.record(.purgeable, bytes: max(0, after - before)); banner = ("Done. Free space changed by \(Fmt.bytes(max(0, after - before))).", false) }
        }
    }

    func forcePurge(floorGB: Int) {
        let b = Purgeable.Balloon(); balloon = b
        busy = "Reclaiming purgeable space…"
        written = 0; purgeableLeft = space?.purgeable ?? 0
        let floor = Int64(max(1, floorGB)) << 30
        Task {
            let r = await Task.detached(priority: .utility) {
                b.run(floor: floor) { w, left in
                    Task { @MainActor in self.written = w; self.purgeableLeft = left }
                }
            }.value
            busy = nil; balloon = nil
            refresh()
            let gained = r.freedAfter - r.freedBefore
            if gained > 0 { Usage.shared.record(.purgeable, bytes: gained) }
            banner = ("\(r.message). Free space went from \(Fmt.bytes(r.freedBefore)) to \(Fmt.bytes(r.freedAfter))"
                      + (gained > 0 ? " (+\(Fmt.bytes(gained)))." : "."), gained <= 0)
        }
    }

    func stop() { balloon?.cancel() }
}

struct PurgeableView: View {
    @Bindable var model: PurgeModel
    @AppStorage("purge.floorGB") private var floorGB = 5
    @State private var plan: Plan?

    enum Plan: String, Identifiable { case thin, force, snapshots; var id: String { rawValue } }

    static func pretty(_ snap: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        guard let d = f.date(from: snap) else { return snap }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Form {
                if let s = model.space {
                    Section("Macintosh HD") {
                        StorageSummary(space: s)
                        LabeledContent("Purgeable", value: Fmt.bytes(s.purgeable))
                        LabeledContent("Free now", value: Fmt.bytes(s.available))
                        LabeledContent("Local snapshots", value: "\(model.snapshots.count)")
                    }
                }
                if let busy = model.busy {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(busy)
                                if model.written > 0 {
                                    Text("Temporary fill \(Fmt.bytes(model.written)) · purgeable left \(Fmt.bytes(model.purgeableLeft))")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Stop", role: .cancel) { model.stop() }.keyboardShortcut(.cancelAction)
                        }
                    }
                }
                if !model.snapshots.isEmpty {
                    Section {
                        ForEach(model.snapshots, id: \.self) { snap in
                            Toggle(isOn: Binding(get: { model.selectedSnapshots.contains(snap) },
                                                 set: { if $0 { model.selectedSnapshots.insert(snap) } else { model.selectedSnapshots.remove(snap) } })) {
                                Label(Self.pretty(snap), systemImage: "clock.arrow.circlepath")
                            }
                        }
                        HStack {
                            Button("Select All") { model.selectedSnapshots = Set(model.snapshots) }
                            Spacer()
                            Button("Delete Selected…") { plan = .snapshots }.disabled(model.selectedSnapshots.isEmpty || model.busy != nil)
                        }
                    } header: { Text("Local Time Machine Snapshots") } footer: {
                        Text("Snapshots are restore points kept on this Mac. Deleting them does not affect your Time Machine backups.")
                    }
                }
                Section("Reclaim") {
                    ActionRow(title: "Ask macOS to Purge",
                              detail: "macOS releases purgeable data and thins snapshots. Review before it runs.",
                              button: "Review…", disabled: model.busy != nil) { plan = .thin }
                    ActionRow(title: "Force Release",
                              detail: "Fills the disk temporarily so macOS evicts purgeable data. Writes a lot of data.",
                              button: "Review…", disabled: model.busy != nil) { plan = .force }
                    Picker("Keep at least this much free", selection: $floorGB) {
                        ForEach([2, 5, 10, 20], id: \.self) { Text("\($0) GB").tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .pane(subtitle: "Space macOS reports as available but still uses for snapshots, caches and offloaded files.") {
            ToolbarItem(placement: .primaryAction) {
                Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(model.busy != nil).help("Refresh (⌘R)")
            }
        }
        .task { model.refresh() }
        .sheet(item: $plan) { p in
            PurgePlanSheet(plan: p, space: model.space, snapshots: model.snapshots.filter { p == .snapshots ? model.selectedSnapshots.contains($0) : true },
                           floorGB: floorGB) {
                switch p {
                case .thin: model.thin()
                case .force: model.forcePurge(floorGB: floorGB)
                case .snapshots: model.deleteSnapshots()
                }
            }
        }
    }
}

/// Shows exactly what an action will touch before the user confirms it.
private struct PurgePlanSheet: View {
    let plan: PurgeableView.Plan
    let space: VolumeSpace?
    let snapshots: [String]
    let floorGB: Int
    let run: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch plan { case .thin: return "Ask macOS to Purge"; case .force: return "Force Release"; case .snapshots: return "Delete Snapshots" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.weight(.semibold))
            Form {
                Section("What will happen") {
                    switch plan {
                    case .thin:
                        line("Asks macOS to free up to \(Fmt.bytes(space?.purgeable ?? 0)) of purgeable space (`tmutil thinlocalsnapshots`, highest urgency).")
                        line("macOS chooses what to give up: local snapshots and caches it can recreate or download again.")
                    case .force:
                        line("Writes a temporary private file until macOS has evicted its purgeable data (up to \(Fmt.bytes(space?.purgeable ?? 0))).")
                        line("Free space never drops below \(floorGB) GB. The file is deleted when done or stopped.")
                        line("Other apps may briefly see low disk space. This writes a lot of data to your SSD.")
                    case .snapshots:
                        line("Deletes \(snapshots.count) local snapshot\(snapshots.count == 1 ? "" : "s") (`tmutil deletelocalsnapshots`).")
                    }
                }
                if !snapshots.isEmpty {
                    Section(plan == .snapshots ? "Will be deleted" : "Local snapshots macOS may remove") {
                        ForEach(snapshots, id: \.self) { Label(PurgeableView.pretty($0), systemImage: "clock.arrow.circlepath") }
                    }
                }
                Section("Not touched") {
                    line("Your documents, apps and Time Machine backups are never modified.")
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(plan == .snapshots ? "Delete" : "Start") { dismiss(); run() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .tint(plan == .snapshots ? .red : .accentColor)
            }
        }
        .padding(20).frame(width: 520, height: 460)
    }

    private func line(_ t: String) -> some View { Text(.init(t)).fixedSize(horizontal: false, vertical: true) }
}

private struct ActionRow: View {
    let title: String, detail: String, button: String
    var disabled = false
    let action: () -> Void
    var body: some View {
        LabeledContent {
            Button(button, action: action).disabled(disabled)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
        }
    }
}
