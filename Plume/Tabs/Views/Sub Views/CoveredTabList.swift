import SwiftUI

extension EnvironmentValues {
    /// Whether the window has hidden the tab list behind a modal surface.
    @Entry var tabListCovered = false
}

/// Keeps a covered list’s native scroll area out of the accessibility hierarchy until dismissal.
struct CoveredTabList: NSViewRepresentable {
    /// Removes only a participating ancestor and restores only the one it changed.
    final class Marker: NSView {
        private weak var area: NSScrollView?

        /// Hides the enclosing scroll area from assistive technology if it was exposed on attachment.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard area == nil, let scroll = enclosingScrollView, scroll.isAccessibilityElement() else { return }
            area = scroll
            scroll.setAccessibilityElement(false)
        }

        /// Returns the attached scroll view to its original accessibility state.
        func restore() {
            area?.setAccessibilityElement(true)
            area = nil
        }
    }

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ marker: Marker, context: Context) {}

    static func dismantleNSView(_ marker: Marker, coordinator: ()) { marker.restore() }
}
