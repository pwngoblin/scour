import SwiftUI
import AppKit
import ScourCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            ScanSettings().tabItem { Label("Scanning", systemImage: "scope") }
        }
        .frame(width: 480, height: 300)
    }
}

private struct GeneralSettings: View {
    @Environment(AppState.self) private var app
    @AppStorage("purge.floorGB") private var floorGB = 5

    var body: some View {
        Form {
            LabeledContent("Full Disk Access") {
                HStack {
                    Text(app.hasFullDiskAccess ? "Granted" : "Not granted")
                        .foregroundStyle(app.hasFullDiskAccess ? .green : .orange)
                    Button("Open System Settings…") { NSWorkspace.shared.open(Permissions.fullDiskAccessSettingsURL) }
                }
            }
            Picker("Keep at least this much free when purging", selection: $floorGB) {
                ForEach([2, 5, 10, 20], id: \.self) { Text("\($0) GB").tag($0) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ScanSettings: View {
    @AppStorage("space.minItemMB") private var minItemMB = 2
    @AppStorage("malware.deep") private var deep = false

    var body: some View {
        Form {
            Picker("Space Lens groups items smaller than", selection: $minItemMB) {
                ForEach([1, 2, 5, 10, 50], id: \.self) { Text("\($0) MB").tag($0) }
            }
            Toggle("Deep malware scan by default", isOn: $deep)
            LabeledContent("Custom malware signatures") {
                Button("Reveal Folder") {
                    let dir = SignatureDB.userFileURL.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                             attributes: [.posixPermissions: 0o700])
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
            }
            Text("Place a signatures.json in that folder to add your own indicators.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
