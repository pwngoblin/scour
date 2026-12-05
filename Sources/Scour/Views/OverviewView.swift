import SwiftUI
import ScourCore

struct OverviewView: View {
    @Environment(AppState.self) private var app
    @State private var space: VolumeSpace?
    @State private var xprotect: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FeatureHeader(title: "Overview", subtitle: "Your Mac at a glance. Everything runs locally; nothing leaves this computer.",
                              symbol: Pane.overview.symbol, tint: Pane.overview.tint) {
                    Button { refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .keyboardShortcut("r")
                }
                FDABanner()

                if let s = space {
                    DiskCard(space: s).padding(.horizontal, 24).padding(.bottom, 20)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                    ForEach(Pane.allCases.filter { $0 != .overview }) { pane in
                        Button { app.selection = pane } label: { PaneCard(pane: pane) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)

                HStack(spacing: 18) {
                    StatusPill(ok: app.hasFullDiskAccess, text: app.hasFullDiskAccess ? "Full Disk Access granted" : "Full Disk Access missing")
                    StatusPill(ok: xprotect != nil, text: "XProtect \(xprotect ?? "not found")")
                }
                .padding(24)
            }
        }
        .task { refresh() }
    }

    private func refresh() {
        space = Purgeable.space()
        xprotect = XProtectInfo.version
        app.refreshPermissions()
    }
}

struct DiskCard: View {
    let space: VolumeSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Macintosh HD", systemImage: "internaldrive").font(.headline)
                Spacer()
                Text("\(Fmt.bytes(space.availableImportant)) available of \(Fmt.bytes(space.total))")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let w = geo.size.width
                let total = Double(max(space.total, 1))
                let usedW = w * Double(space.total - space.availableImportant) / total
                let purgW = w * Double(space.purgeable) / total
                HStack(spacing: 0) {
                    Rectangle().fill(Color.accentColor.gradient).frame(width: max(0, usedW))
                    Rectangle().fill(Color.teal.opacity(0.55)).frame(width: max(0, purgW))
                    Rectangle().fill(Color.secondary.opacity(0.15))
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .frame(height: 14)
            HStack(spacing: 18) {
                Legend(color: .accentColor, text: "Used", value: space.total - space.availableImportant)
                Legend(color: .teal.opacity(0.55), text: "Purgeable", value: space.purgeable)
                Legend(color: .secondary.opacity(0.25), text: "Free", value: space.available)
            }
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator, lineWidth: 1))
    }
}

private struct Legend: View {
    let color: Color; let text: String; let value: Int64
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.caption).foregroundStyle(.secondary)
            Text(Fmt.bytes(value)).font(.caption.monospacedDigit())
        }
    }
}

private struct PaneCard: View {
    let pane: Pane
    @State private var hover = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: pane.symbol)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(pane.tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title).font(.headline)
                Text(pane.blurb).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)  // equal card heights in the grid
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(hover ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.background.secondary),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator, lineWidth: 1))
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
    }
}

private struct StatusPill: View {
    let ok: Bool; let text: String
    var body: some View {
        Label(text, systemImage: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            .font(.callout).foregroundStyle(ok ? Color.green : Color.orange)
    }
}

extension Pane {
    var blurb: String {
        switch self {
        case .overview: return ""
        case .uninstaller: return "Remove apps completely, including support files and agents."
        case .leftovers: return "Find files left behind by apps you already deleted."
        case .malware: return "Check for known adware, malware and suspicious persistence."
        case .launchItems: return "Review everything that starts automatically."
        case .spaceLens: return "Map what takes up space, anywhere on disk."
        case .purgeable: return "Reclaim space macOS is holding as purgeable."
        }
    }
}
