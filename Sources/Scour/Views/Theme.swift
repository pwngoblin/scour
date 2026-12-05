import SwiftUI
import AppKit

/// Layout constants shared by every pane.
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
}

extension Color {
    /// Text-safe version of a status colour: darkened in light appearance (system orange/green on white is ~2:1),
    /// unchanged in dark appearance where the system colour already has enough contrast.
    static func legible(_ c: Color) -> Color {
        let base = NSColor(c)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return dark ? base : (base.blended(withFraction: 0.5, of: .black) ?? base)
        })
    }
}

extension Notification.Name { static let scourRefresh = Notification.Name("scour.refresh") }
