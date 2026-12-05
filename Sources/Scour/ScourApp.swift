import SwiftUI
import AppKit
import ScourCore

@main
struct ScourApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppState()

    var body: some Scene {
        WindowGroup("Scour", id: "main") {
            ContentView()
                .environment(app)
                .frame(minWidth: 920, minHeight: 600)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                ForEach(Array(Pane.allCases.enumerated()), id: \.element) { i, s in
                    Button(s.title) { app.selection = s }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView().environment(app)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Remove a purge balloon left behind if the app was killed mid-purge.
        Purgeable.cleanupStaleBalloon()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case overview, uninstaller, leftovers, malware, launchItems, spaceLens, aiModels, developer, purgeable
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .uninstaller: return "Uninstaller"
        case .leftovers: return "Leftovers"
        case .malware: return "Malware Scan"
        case .launchItems: return "Launch Agents"
        case .spaceLens: return "Space Lens"
        case .aiModels: return "AI & MCP"
        case .developer: return "Developer Junk"
        case .purgeable: return "Purgeable Space"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.33percent"
        case .uninstaller: return "trash.square"
        case .leftovers: return "archivebox"
        case .malware: return "checkmark.shield"
        case .launchItems: return "bolt.horizontal.circle"
        case .spaceLens: return "circle.hexagongrid"
        case .aiModels: return "cpu"
        case .developer: return "hammer"
        case .purgeable: return "externaldrive.badge.timemachine"
        }
    }
    var tint: Color {
        switch self {
        case .overview: return .blue
        case .uninstaller: return .pink
        case .leftovers: return .orange
        case .malware: return .green
        case .launchItems: return .yellow
        case .spaceLens: return .indigo
        case .aiModels: return .purple
        case .developer: return .brown
        case .purgeable: return .teal
        }
    }
    var group: String {
        switch self {
        case .overview: return ""
        case .uninstaller, .leftovers: return "Applications"
        case .malware, .launchItems: return "Protection"
        case .spaceLens, .aiModels, .developer, .purgeable: return "Storage"
        }
    }
}

@MainActor @Observable
final class AppState {
    var selection: Pane? = .overview
    var hasFullDiskAccess = Permissions.hasFullDiskAccess

    let uninstaller = UninstallerModel()
    let leftovers = LeftoversModel()
    let malware = MalwareModel()
    let launch = LaunchModel()
    let space = SpaceModel()
    let ai = AIModel_VM()
    let dev = DevModel()
    let purge = PurgeModel()

    /// True while a pane's long-running work is going; drives the sidebar spinner.
    func isBusy(_ p: Pane) -> Bool {
        switch p {
        case .overview: return false
        case .uninstaller: return uninstaller.loading
        case .leftovers: return leftovers.scanning
        case .malware: return malware.scanning
        case .launchItems: return launch.scanning
        case .spaceLens: return space.scanning || space.findingDuplicates
        case .aiModels: return ai.scanning
        case .developer: return dev.scanning
        case .purgeable: return purge.busy != nil
        }
    }

    func refreshPermissions() { hasFullDiskAccess = Permissions.hasFullDiskAccess }
}

struct ContentView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(selection: $app.selection) {
                ForEach(["", "Applications", "Protection", "Storage"], id: \.self) { group in
                    let items = Pane.allCases.filter { $0.group == group }
                    if group.isEmpty {
                        ForEach(items) { SidebarRow(section: $0, busy: app.isBusy($0)) }
                    } else {
                        Section(group) { ForEach(items) { SidebarRow(section: $0, busy: app.isBusy($0)) } }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            Group {
                switch app.selection ?? .overview {
                case .overview: OverviewView()
                case .uninstaller: UninstallerView(model: app.uninstaller)
                case .leftovers: LeftoversView(model: app.leftovers)
                case .malware: MalwareView(model: app.malware)
                case .launchItems: LaunchItemsView(model: app.launch)
                case .spaceLens: SpaceLensView(model: app.space)
                case .aiModels: AIModelsView(model: app.ai)
                case .developer: DeveloperView(model: app.dev)
                case .purgeable: PurgeableView(model: app.purge)
                }
            }
            .navigationTitle((app.selection ?? .overview).title)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshPermissions()
        }
    }
}

private struct SidebarRow: View {
    let section: Pane
    let busy: Bool
    var body: some View {
        Label {
            HStack {
                Text(section.title)
                Spacer()
                if busy { ProgressView().controlSize(.mini).help("Working in the background") }
            }
        } icon: {
            Image(systemName: section.symbol).foregroundStyle(section.tint)
        }
        .tag(section)
    }
}
