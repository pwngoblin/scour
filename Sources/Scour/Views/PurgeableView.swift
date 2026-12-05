import SwiftUI
import ScourCore

@MainActor @Observable
final class PurgeModel {
    var space: VolumeSpace?
    var snapshots: [String] = []
    var busy: String?
    var banner: (text: String, error: Bool)?
    var written: Int64 = 0
    var purgeableLeft: Int64 = 0
    private var balloon: Purgeable.Balloon?

    func refresh() {
        Task {
            let (s, snaps) = await Task.detached { (Purgeable.space(), Purgeable.localSnapshots()) }.value
            space = s; snapshots = snaps
        }
    }

    func deleteSnapshots() {
        let list = snapshots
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
            else { banner = ("Done. Free space changed by \(Fmt.bytes(max(0, after - before))).", false) }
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
            banner = ("\(r.message). Free space went from \(Fmt.bytes(r.freedBefore)) to \(Fmt.bytes(r.freedAfter))"
                      + (gained > 0 ? " (+\(Fmt.bytes(gained)))." : "."), gained <= 0)
        }
    }

    func stop() { balloon?.cancel() }
}

struct PurgeableView: View {
    @Bindable var model: PurgeModel
    @AppStorage("purge.floorGB") private var floorGB = 5
    @State private var confirmForce = false

    var body: some View {
        VStack(spacing: 0) {
            FeatureHeader(title: "Purgeable Space",
                          subtitle: "Space macOS reports as available but is still using for snapshots, caches and offloaded files.",
                          symbol: Pane.purgeable.symbol, tint: Pane.purgeable.tint) {
                Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(model.busy != nil)
            }
            if let b = model.banner { ResultBanner(text: b.text, isError: b.error) { model.banner = nil } }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let s = model.space {
                        DiskCard(space: s)
                        HStack(spacing: 14) {
                            Metric(title: "Purgeable", value: s.purgeable, tint: .teal)
                            Metric(title: "Free now", value: s.available, tint: .secondary)
                            Metric(title: "Local snapshots", text: "\(model.snapshots.count)", tint: .purple)
                        }
                    }
                    if let busy = model.busy {
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(busy).font(.headline)
                                if model.written > 0 {
                                    Text("Temporary fill \(Fmt.bytes(model.written)) · purgeable left \(Fmt.bytes(model.purgeableLeft))")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Stop", role: .cancel) { model.stop() }.keyboardShortcut(.cancelAction)
                        }
                        .padding(14).background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
                    }
                    ActionCard(symbol: "clock.arrow.circlepath", title: "Delete Local Time Machine Snapshots",
                               detail: model.snapshots.isEmpty ? "No local snapshots on this Mac."
                                   : model.snapshots.map { $0 }.joined(separator: ", "),
                               button: "Delete \(model.snapshots.count)", disabled: model.snapshots.isEmpty || model.busy != nil) {
                        model.deleteSnapshots()
                    }
                    ActionCard(symbol: "wand.and.sparkles", title: "Ask macOS to Purge",
                               detail: "Requests that the system release purgeable caches and thin snapshots at the highest urgency (tmutil thinlocalsnapshots). Safe and quick.",
                               button: "Purge", disabled: model.busy != nil) {
                        model.thin()
                    }
                    ActionCard(symbol: "externaldrive.fill.badge.minus", title: "Force Release (Pressure Fill)",
                               detail: "Temporarily fills the disk with a private file so macOS evicts purgeable data, then deletes it. Free space never drops below \(floorGB) GB. Writes a lot of data — use occasionally.",
                               button: "Start", disabled: model.busy != nil) {
                        confirmForce = true
                    }
                    Picker("Safety floor", selection: $floorGB) {
                        ForEach([2, 5, 10, 20], id: \.self) { Text("\($0) GB").tag($0) }
                    }
                    .pickerStyle(.segmented).frame(maxWidth: 320)
                }
                .padding(24)
            }
        }
        .task { model.refresh() }
        .confirmationDialog("Force macOS to release purgeable space?", isPresented: $confirmForce, titleVisibility: .visible) {
            Button("Start") { model.forcePurge(floorGB: floorGB) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Other apps may briefly see low disk space. You can stop at any time; the temporary file is always removed.")
        }
    }
}

private struct Metric: View {
    let title: String
    var value: Int64 = 0
    var text: String? = nil
    let tint: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text ?? Fmt.bytes(value)).font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator, lineWidth: 1))
    }
}

private struct ActionCard: View {
    let symbol: String, title: String, detail: String, button: String
    var disabled = false
    let action: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.teal).frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(4)
            }
            Spacer()
            Button(button, action: action).controlSize(.large).disabled(disabled)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator, lineWidth: 1))
    }
}
