import Foundation
import ScourCore

/// Observable view of the on-disk usage statistics, shared by every pane.
@MainActor @Observable
final class Usage {
    static let shared = Usage()
    private(set) var data = UsageStore.shared.snapshot

    /// Records a Trash operation (what was actually moved).
    func record(_ tool: UsageTool, _ report: Remover.Report) {
        data = UsageStore.shared.record(tool, bytes: report.bytes, items: report.removed.count)
    }
    func record(_ tool: UsageTool, bytes: Int64, items: Int = 1) {
        data = UsageStore.shared.record(tool, bytes: bytes, items: items)
    }
    func reset() { UsageStore.shared.reset(); data = UsageStore.shared.snapshot }
}
