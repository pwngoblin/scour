import SwiftUI
import AppKit
import ScourCore

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @AppStorage("space.minItemMB") private var minItemMB = 2
    @AppStorage("purge.floorGB") private var floorGB = 5
    @AppStorage("malware.deep") private var deep = false

    var body: some View {
        Form {
            Section("Permissions") {
                LabeledContent("Full Disk Access") {
                    HStack {
                        Text(app.hasFullDiskAccess ? "Granted" : "Not granted")
                            .foregroundStyle(app.hasFullDiskAccess ? .green : .orange)
                        Button("Open Settings") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettingsURL) }
                    }
                }
            }
            Section("Space Lens") {
                Picker("Group items smaller than", selection: $minItemMB) {
                    ForEach([1, 2, 5, 10, 50], id: \.self) { Text("\($0) MB").tag($0) }
                }
            }
            Section("Purgeable Space") {
                Picker("Keep at least this much free", selection: $floorGB) {
                    ForEach([2, 5, 10, 20], id: \.self) { Text("\($0) GB").tag($0) }
                }
            }
            Section("Malware Scan") {
                Toggle("Deep scan by default", isOn: $deep)
                LabeledContent("Custom signatures") {
                    Button("Reveal Folder") {
                        let dir = SignatureDB.userFileURL.deletingLastPathComponent()
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                                 attributes: [.posixPermissions: 0o700])
                        NSWorkspace.shared.activateFileViewerSelecting([dir])
                    }
                }
                Text("Place a signatures.json there to add your own indicators (same schema as the built-in set).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(.vertical, 8)
    }
}
