import SwiftUI
import AppKit
import ScourCore

// MARK: - Progress

struct ScanningView: View {
    let title: String
    let detail: String
    var fraction: Double? = nil
    var onCancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            if let f = fraction {
                ProgressView(value: min(max(f, 0), 1)).frame(width: 260)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(title).font(.headline)
            Text(detail).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
            if let onCancel {
                Button("Stop", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// MARK: - Banners

struct FDABanner: View {
    @Environment(AppState.self) private var app

    var body: some View {
        if !app.hasFullDiskAccess {
            HStack(spacing: 8) {
                Image(systemName: "lock.fill").foregroundStyle(Color.legible(.orange))
                Text("Full Disk Access is off, so some folders can’t be read.").font(.callout)
                Spacer()
                Button("Open Settings…") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettingsURL) }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous))
            .padding(.horizontal, Metrics.page).padding(.vertical, Metrics.tight)
        }
    }
}

struct ResultBanner: View {
    let text: String
    var isError = false
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .orange : .green)
            Text(text).font(.callout).textSelection(.enabled)
            Spacer()
            Button { onDismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background((isError ? Color.orange : Color.green).opacity(0.12), in: RoundedRectangle(cornerRadius: Metrics.corner, style: .continuous))
        .padding(.horizontal, Metrics.page).padding(.bottom, Metrics.tight)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Rows

struct FileIcon: View {
    let url: URL
    var size: CGFloat = 20
    var body: some View {
        Image(nsImage: IconCache.icon(for: url))
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
    }
}

@MainActor
enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func icon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let i = cache.object(forKey: key) { return i }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(i, forKey: key)
        return i
    }
}

struct SizeText: View {
    let bytes: Int64
    var body: some View {
        Text(Fmt.bytes(bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            .frame(minWidth: 72, alignment: .trailing)
    }
}

struct FoundItemRow: View {
    let item: FoundItem
    @Binding var isOn: Bool

    /// A 0-byte folder we cannot list is a privacy-protected one, not an empty one.
    private var unreadable: Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: item.url.path)) == nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $isOn).toggleStyle(.checkbox).labelsHidden()
            FileIcon(url: item.url)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if item.system { Tag(text: "System", color: .purple) }
                    if item.kind.mayContainUserData { Tag(text: "May contain data", color: .orange) }
                    if item.confidence == .low { Tag(text: "Same vendor installed", color: .gray) }
                    else if item.confidence == .medium && !item.kind.mayContainUserData { Tag(text: "Review", color: .gray) }
                }
                Text(item.url.deletingLastPathComponent().path.abbreviatingHome)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if item.size == 0 && unreadable {
                Text("No access").font(.callout).foregroundStyle(Color.legible(.orange))
                    .frame(minWidth: 72, alignment: .trailing)
                    .help("macOS blocked reading this folder. Grant Scour Full Disk Access to see its size.")
            } else {
                SizeText(bytes: item.size)
            }
        }
        .contentShape(Rectangle())
        .contextMenu { RevealMenu(url: item.url) }
    }
}

struct Tag: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .foregroundStyle(Color.legible(color))
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct RevealMenu: View {
    let url: URL
    var body: some View {
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
    }
}

// MARK: - Footer action bar

struct ActionBar<Leading: View>: View {
    let selectedCount: Int
    let selectedBytes: Int64
    let actionTitle: String
    var role: ButtonRole? = .destructive
    var disabled = false
    let action: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 12) {
            // Full buttons when there is room, otherwise collapse them into a menu (narrow detail column).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { leading }.fixedSize()
                Menu { leading } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Selection options")
            }
            Spacer(minLength: 8)
            Text(selectedCount == 0 ? "Nothing selected" : "\(selectedCount) selected · \(Fmt.bytes(selectedBytes))")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1).fixedSize()
            Button(role: role, action: action) { Text(actionTitle).frame(minWidth: 90) }
                .buttonStyle(.borderedProminent)
                .tint(role == .destructive ? .red : .accentColor)
                .disabled(selectedCount == 0 || disabled)
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, Metrics.page).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

extension Remover.Report {
    /// Result banner for a Trash operation: the summary, plus the first failure reason if any.
    var banner: (text: String, error: Bool) {
        (summary + (failed.first.map { " (\($0.reason))" } ?? ""), !failed.isEmpty)
    }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}

extension View {
    /// Standard confirmation for every destructive action.
    func trashConfirmation(isPresented: Binding<Bool>, count: Int, bytes: Int64?, extra: String? = nil,
                           perform: @escaping () -> Void) -> some View {
        confirmationDialog("Move \(count) item\(count == 1 ? "" : "s") to the Trash?",
                           isPresented: isPresented, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive, action: perform)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((bytes.map { "\(Fmt.bytes($0)) will be moved to the Trash. " } ?? "Files will be moved to the Trash. ")
                 + "You can restore items from the Trash until you empty it."
                 + (extra.map { "\n\n" + $0 } ?? ""))
        }
    }
}
