import SwiftUI

/// Layout constants shared by every pane. Multiples of 4 pt, following the HIG spacing grid.
enum Metrics {
    static let page: CGFloat = 20          // horizontal inset of banners and bars
    static let gap: CGFloat = 12
    static let tight: CGFloat = 6
    static let corner: CGFloat = 10
    static let rowIcon: CGFloat = 20
}

extension View {
    /// Standard pane chrome: subtitle in the title bar, actions in the window toolbar.
    func pane<T: ToolbarContent>(subtitle: String, @ToolbarContentBuilder toolbar: () -> T) -> some View {
        navigationSubtitle(subtitle).toolbar(content: toolbar)
    }
    func pane(subtitle: String) -> some View { navigationSubtitle(subtitle) }
}
