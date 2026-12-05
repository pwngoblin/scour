import SwiftUI
import Charts
import ScourCore

struct OverviewView: View {
    @Environment(AppState.self) private var app
    @State private var usage = Usage.shared
    @State private var space: VolumeSpace?
    @State private var xprotect: String?
    @State private var trashBytes: Int64?
    @State private var confirmReset = false
    @State private var confirmEmpty = false
    @State private var emptyResult: String?

    private var data: UsageData { usage.data }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryRow
                HStack(alignment: .top, spacing: 16) {
                    storageCard
                    activityCard
                }
                .fixedSize(horizontal: false, vertical: true)
                if !suggestions.isEmpty { suggestionsCard }
                toolsGrid
                statusRow
            }
            .padding(Metrics.page)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .pane(subtitle: "Everything runs on this Mac. Nothing is uploaded.") {
            ToolbarItem(placement: .primaryAction) {
                Button { refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").help("Refresh (⌘R)")
            }
        }
        .task { refresh() }
        .confirmationDialog("Empty the Trash?", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("Empty Trash", role: .destructive) { emptyTrash() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("\(Fmt.bytes(trashBytes ?? 0)) will be permanently deleted. This cannot be undone.") }
        .alert("Trash", isPresented: Binding(get: { emptyResult != nil }, set: { if !$0 { emptyResult = nil } })) {
            Button("OK") { emptyResult = nil }
        } message: { Text(emptyResult ?? "") }
        .confirmationDialog("Reset statistics?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { usage.reset() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Clears the totals and history stored in Scour’s statistics file. Your files are not touched.") }
    }

    // MARK: Sections

    private var summaryRow: some View {
        HStack(spacing: 16) {
            Tile(title: "Space cleaned", value: Fmt.bytes(data.total.bytes), symbol: "sparkles", tint: .accentColor,
                 footnote: data.total.runs == 0 ? "Nothing cleaned yet" : "Since \(data.since.formatted(date: .abbreviated, time: .omitted))")
            Tile(title: "Items removed", value: data.total.items.formatted(), symbol: "trash", tint: .pink,
                 footnote: "\(data.total.runs) cleanup\(data.total.runs == 1 ? "" : "s")")
            Tile(title: "Last cleanup", value: data.events.last.map { $0.date.formatted(.relative(presentation: .named)) } ?? "—",
                 symbol: "clock", tint: .orange,
                 footnote: data.events.last.map { "\(Fmt.bytes($0.bytes)) · \(Pane(tool: $0.tool).title)" } ?? "")
            Tile(title: "In the Trash", value: trashBytes.map(Fmt.bytes) ?? "…", symbol: "trash.circle", tint: .teal,
                 footnote: "Space is reclaimed once it is emptied",
                 action: ("Empty Trash…", { confirmEmpty = true }), actionDisabled: (trashBytes ?? 0) == 0)
        }
    }

    private var storageCard: some View {
        GroupBox {
            if let s = space { StorageSummary(space: s).frame(maxWidth: .infinity, alignment: .leading) }
            else { ProgressView().frame(maxWidth: .infinity) }
        } label: { Label("Macintosh HD", systemImage: "internaldrive").font(.headline) }
    }

    private var activityCard: some View {
        GroupBox {
            if data.total.runs == 0 {
                Text("Cleanups you do with Scour are tallied here.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Chart(UsageTool.allCases.filter { (data.byTool[$0]?.bytes ?? 0) > 0 }, id: \.self) { t in
                        BarMark(x: .value("Bytes", data.byTool[t]?.bytes ?? 0), y: .value("Tool", Pane(tool: t).title))
                            .foregroundStyle(Pane(tool: t).tint)
                            .annotation(position: .trailing) {
                                Text(Fmt.bytes(data.byTool[t]?.bytes ?? 0)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                    }
                    .chartXAxis(.hidden)
                    .frame(height: CGFloat(max(1, data.byTool.filter { $0.value.bytes > 0 }.count)) * 28 + 8)
                    Divider()
                    ForEach(Array(data.events.suffix(3).reversed()), id: \.date) { e in
                        HStack {
                            Image(systemName: Pane(tool: e.tool).symbol).foregroundStyle(Pane(tool: e.tool).tint).frame(width: Metrics.rowIcon)
                            Text(Pane(tool: e.tool).title)
                            Spacer()
                            Text(Fmt.bytes(e.bytes)).monospacedDigit()
                            Text(e.date.formatted(.relative(presentation: .named))).foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                    Button("Reset Statistics…") { confirmReset = true }.buttonStyle(.link).font(.caption)
                }
            }
        } label: { Label("Activity", systemImage: "chart.bar").font(.headline) }
    }

    private struct Suggestion: Identifiable { let id = UUID(); let text: String; let detail: String; let pane: Pane }

    private var suggestions: [Suggestion] {
        var out: [Suggestion] = []
        if let s = space, s.purgeable > 1 << 30 {
            out.append(.init(text: "\(Fmt.bytes(s.purgeable)) is purgeable", detail: "macOS can release it, but it counts as used until it does.", pane: .purgeable))
        }
        if let t = trashBytes, t > 1 << 30 {
            out.append(.init(text: "\(Fmt.bytes(t)) is waiting in the Trash", detail: "Empty the Trash in Finder to actually free it.", pane: .spaceLens))
        }
        if !app.hasFullDiskAccess {
            out.append(.init(text: "Full Disk Access is off", detail: "Space Lens and Leftovers can’t see protected folders.", pane: .overview))
        }
        return out
    }

    private var suggestionsCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(suggestions) { s in
                    HStack {
                        Image(systemName: "lightbulb").foregroundStyle(.yellow).frame(width: Metrics.rowIcon)
                        VStack(alignment: .leading, spacing: 1) { Text(s.text); Text(s.detail).font(.callout).foregroundStyle(.secondary) }
                        Spacer()
                        if s.pane == .overview {
                            Button("Open Settings…") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettingsURL) }
                        } else {
                            Button("Open \(s.pane.title)") { app.selection = s.pane }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: { Label("Suggestions", systemImage: "wand.and.stars").font(.headline) }
    }

    private var toolsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
            ForEach(Pane.allCases.filter { $0 != .overview }) { pane in
                Button { app.selection = pane } label: { ToolCard(pane: pane) }.buttonStyle(.plain)
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: 20) {
            Label(app.hasFullDiskAccess ? "Full Disk Access granted" : "Full Disk Access missing",
                  systemImage: app.hasFullDiskAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(app.hasFullDiskAccess ? .green : .orange)
            Label("XProtect \(xprotect ?? "not found")", systemImage: "checkmark.shield")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .font(.callout)
    }

    private func emptyTrash() {
        Task {
            let err = await Task.detached { Remover.emptyTrash() }.value
            emptyResult = err ?? "The Trash was emptied."
            refresh()
        }
    }

    private func refresh() {
        space = Purgeable.space()
        xprotect = XProtectInfo.version
        app.refreshPermissions()
        Task {
            trashBytes = await Task.detached(priority: .utility) {
                DiskSize.allocated(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
            }.value
        }
    }
}

private struct Tile: View {
    let title: String, value: String, symbol: String, tint: Color, footnote: String
    var action: (String, () -> Void)? = nil
    var actionDisabled = false
    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                Text(value).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(footnote).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let (t, run) = action { Button(t, action: run).buttonStyle(.link).font(.caption).disabled(actionDisabled) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: { Label(title, systemImage: symbol).foregroundStyle(tint).font(.callout.weight(.medium)) }
    }
}

private struct ToolCard: View {
    let pane: Pane
    @State private var hover = false
    var body: some View {
        HStack(spacing: Metrics.gap) {
            Image(systemName: pane.symbol).font(.title3).foregroundStyle(pane.tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(pane.title).font(.headline)
                Text(pane.blurb).font(.callout).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(hover ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.fill.quaternary),
                    in: RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous))
        .onHover { h in withAnimation(.smooth(duration: 0.15)) { hover = h } }
    }
}

/// Used / purgeable / free bar with a legend, in the style of System Settings ▸ Storage.
struct StorageSummary: View {
    let space: VolumeSpace

    var body: some View {
        let used = space.total - space.availableImportant
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Fmt.bytes(space.availableImportant)).font(.title2.weight(.semibold).monospacedDigit())
                Text("available of \(Fmt.bytes(space.total))").foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let total = Double(max(space.total, 1))
                HStack(spacing: 1.5) {
                    segment(.accentColor, geo.size.width * Double(used) / total)
                    segment(.teal, geo.size.width * Double(space.purgeable) / total)
                    Capsule().fill(.quaternary)
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .accessibilityElement()
            .accessibilityLabel("Storage: \(Fmt.bytes(used)) used, \(Fmt.bytes(space.purgeable)) purgeable, \(Fmt.bytes(space.available)) free")
            HStack(spacing: 20) {
                legend(.accentColor, "Used", used)
                legend(.teal, "Purgeable", space.purgeable)
                legend(Color(nsColor: .tertiaryLabelColor), "Free now", space.available)
            }
            .help("“Available” matches System Settings: free space plus purgeable space macOS reclaims on demand.")
        }
        .padding(.vertical, 4)
    }

    private func segment(_ c: Color, _ w: Double) -> some View {
        Rectangle().fill(c).frame(width: max(0, w))
    }
    private func legend(_ c: Color, _ t: String, _ v: Int64) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 8, height: 8)
            Text(t).foregroundStyle(.secondary)
            Text(Fmt.bytes(v)).monospacedDigit()
        }
        .font(.callout)
    }
}

extension Pane {
    var blurb: String {
        switch self {
        case .overview: return ""
        case .uninstaller: return "Remove apps completely, with their support files."
        case .leftovers: return "Files left behind by apps you already deleted."
        case .malware: return "Known adware, malware and suspicious persistence."
        case .launchItems: return "Everything that starts automatically."
        case .spaceLens: return "Map what takes up space, anywhere on disk."
        case .aiModels: return "Local LLMs, model caches and MCP servers."
        case .developer: return "Xcode, package caches and old build folders."
        case .purgeable: return "Space macOS holds as purgeable."
        }
    }
}

extension Pane {
    init(tool: UsageTool) {
        switch tool {
        case .uninstaller: self = .uninstaller
        case .leftovers: self = .leftovers
        case .malware: self = .malware
        case .launchItems: self = .launchItems
        case .spaceLens: self = .spaceLens
        case .aiModels: self = .aiModels
        case .developer: self = .developer
        case .purgeable: self = .purgeable
        }
    }
}
