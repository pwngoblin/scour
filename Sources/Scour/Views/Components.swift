import SwiftUI
import AppKit
import ScourCore

// MARK: - Header

struct FeatureHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }
}

// MARK: - Progress

struct ScanningView: View {
    let title: String
    let detail: String
    var onCancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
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
            HStack(spacing: 10) {
                Image(systemName: "lock.trianglebadge.exclamationmark").foregroundStyle(.orange)
                Text("Grant Full Disk Access for complete results. Some folders can't be read without it.")
                    .font(.callout)
                Spacer()
                Button("Open Settings") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettingsURL) }
                Button("Re-check") { app.refreshPermissions() }
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.orange.opacity(0.25), lineWidth: 1))
            .padding(.horizontal, 24).padding(.bottom, 8)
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
                .buttonStyle(.borderless).help("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.separator, lineWidth: 1))
        .padding(.horizontal, 24).padding(.bottom, 8)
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
                Text("No access").font(.callout).foregroundStyle(.orange)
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
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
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
                .controlSize(.large)
                .disabled(selectedCount == 0 || disabled)
                .keyboardShortcut(.delete, modifiers: .command)
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

extension String {
    var abbreviatingHome: String { (self as NSString).abbreviatingWithTildeInPath }
}

extension View {
    /// Standard confirmation for every destructive action.
    func trashConfirmation(isPresented: Binding<Bool>, count: Int, bytes: Int64, extra: String? = nil,
                           perform: @escaping () -> Void) -> some View {
        confirmationDialog("Move \(count) item\(count == 1 ? "" : "s") to the Trash?",
                           isPresented: isPresented, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive, action: perform)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(Fmt.bytes(bytes)) will be moved to the Trash. You can restore items from the Trash until you empty it."
                 + (extra.map { "\n\n" + $0 } ?? ""))
        }
    }
}
