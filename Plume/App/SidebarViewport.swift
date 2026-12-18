import SwiftUI

/// Reserves the live width of the fixed sidebar without recreating the page.
@Animatable
struct SidebarViewport: ViewModifier {
    /// The current column width in points, zero for a hidden or floating sidebar.
    var width: CGFloat

    /// Proposes the remaining window width to the document at each step of the slide.
    ///
    /// - Parameter content: The mounted document and its native controls.
    /// - Returns: A page whose trailing edge stays at the window edge.
    func body(content: Content) -> some View {
        // Group adjacent widths so a heavy page has time to paint each change.
        let step = Theme.sidebar / 12
        let column = min(Theme.sidebar, max(0, ((width / step).rounded() * step).rounded()))
        content
            .environment(\.documentInset, column)
            .clipped()
            .contentShape(Rectangle())
            .padding(.leading, column)
    }
}
