import SwiftUI

/// Names the native container of a SwiftUI sheet or popover for assistive technology.
struct PresentationLabel: NSViewRepresentable {
    /// The localized title of this presentation.
    let name: String

    /// Sets the host label when attached, without observing layout changes.
    final class Marker: NSView {
        /// The title of the presented content.
        var name = ""

        private weak var host: NSWindow?

        /// Tracks the destination weakly so pending accessibility work can detect removal.
        ///
        /// - Parameter newWindow: The destination window, or nil when the marker detaches.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            host = newWindow
            super.viewWillMove(toWindow: newWindow)
        }

        /// Schedules naming the presented sheet or popover once AppKit has attached the marker.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard host != nil else { return }
            Task { @MainActor [weak self] in self?.labelPresentation() }
        }

        private func labelPresentation() {
            guard let window = host, window.isSheet || window.accessibilityRole() == .popover else { return }
            window.setAccessibilityLabel(name)
            window.contentView?.setAccessibilityLabel(name)
            window.contentViewController?.view.setAccessibilityLabel(name)
        }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.name = name
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) {}
}
