import SwiftUI
import ScourCore

@MainActor @Observable
final class AppState {
    var selection: Pane? = .overview
    var hasFullDiskAccess = Permissions.hasFullDiskAccess

    let uninstaller = UninstallerModel()
    let leftovers = LeftoversModel()
    let malware = MalwareModel()
    let launch = LaunchModel()
    let space = SpaceModel()
    let ai = AIModelsModel()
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

    /// ⌘R: (re)run the current pane's primary scan.
    func refreshCurrent() {
        let d = UserDefaults.standard
        switch selection ?? .overview {
        case .overview: NotificationCenter.default.post(name: .scourRefresh, object: nil)
        case .uninstaller: uninstaller.load()
        case .leftovers: leftovers.scan()
        case .malware: malware.scan(deep: d.bool(forKey: "malware.deep"))
        case .launchItems: launch.scan()
        case .spaceLens:
            let mb = d.object(forKey: "space.minItemMB") as? Int ?? 2
            space.scan(space.target, minItemMB: mb)
        case .aiModels: ai.scan()
        case .developer: dev.scan()
        case .purgeable: purge.refresh()
        }
    }

    func refreshPermissions() { hasFullDiskAccess = Permissions.hasFullDiskAccess }
}
