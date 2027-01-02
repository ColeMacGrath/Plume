import SwiftUI

/// Reports the pointer over a place without taking a click or a drag from what lies below.
///
/// SwiftUI’s own hover can miss rows inside a focusable, draggable scroll view, and a view that receives it would keep
/// the clicks meant for a web page or a native divider.
struct HoverTracking: NSViewRepresentable {
    /// Whether the pointer is inside the visible bounds.
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: view,
                userInfo: nil))
        return view
    }

    func updateNSView(_ view: Surface, context: Context) { view.hovering = $hovering }

    /// Watches its visible bounds and lets every click through.
    final class Surface: NSView {
        /// Receives each change.
        var hovering: Binding<Bool>?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { hovering?.wrappedValue = true }
        override func mouseExited(with event: NSEvent) { hovering?.wrappedValue = false }
    }
}

extension View {
    /// Reports the pointer over this view and a little beyond its top and leading edges.
    ///
    /// - Parameters:
    ///   - hovering: Turns true while the pointer is there.
    ///   - reach: How far the place goes beyond the two edges.
    /// - Returns: The same view, without a change to its size.
    func tracksHover(_ hovering: Binding<Bool>, reach: CGSize) -> some View {
        background {
            HoverTracking(hovering: hovering)
                .padding(.leading, -reach.width)
                .padding(.top, -reach.height)
                .accessibilityHidden(true)
        }
    }
}
