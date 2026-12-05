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
            CommandGroup(after: .toolbar) {
                Button("Scan / Refresh") { app.refreshCurrent() }.keyboardShortcut("r")
            }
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
