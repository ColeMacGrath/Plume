import SwiftUI

/// Reserves the live width of the sidebar’s column without recreating the page.
@Animatable
struct SidebarViewport: ViewModifier {
    /// The current column width in points, zero for a hidden or floating sidebar.
    var width: CGFloat
    /// The width at the end of a slide, or nil when the caller sets each width itself.
    @AnimatableIgnored var target: CGFloat?

    /// Proposes the remaining window width to the document at each step of the slide.
    ///
    /// - Parameter content: The mounted document and its native controls.
    /// - Returns: A page whose trailing edge stays at the window edge.
    func body(content: Content) -> some View {
        // Group adjacent widths so a heavy page has time to paint each change. A drag arrives in whole points.
        // Rounding down keeps the page under the moving glass, never a gap beside it.
        let step = Theme.sidebar / 12
        let sliding = target.map { abs($0 - width) >= 0.5 } ?? false
        let column = max(
            0, sliding ? ((width / step).rounded(.down) * step).rounded(.down) : (target ?? width).rounded())
        content
            .environment(\.documentInset, column)
            .clipped()
            .contentShape(Rectangle())
            .padding(.leading, column)
    }
}
