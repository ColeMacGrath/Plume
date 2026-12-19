import SwiftUI

/// Labels the system split pane that contains a document or a waiting slot.
struct SplitPaneLabel: NSViewRepresentable {
    /// The localized name of this stationary side, independent of the tab it displays.
    let name: String

    /// Finds the nearest split pane when the view joins a window.
    final class Marker: NSView {
        /// The name to give the outer native pane.
        var name = ""

        private weak var host: NSWindow?

        /// Tracks the destination weakly so pending accessibility work can detect removal.
        ///
        /// - Parameter newWindow: The destination window, or nil when the marker detaches.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            host = newWindow
            super.viewWillMove(toWindow: newWindow)
        }

        /// Schedules naming the split pane once AppKit has attached the marker.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard host != nil else { return }
            // Let AppKit finish connecting the split before asking for its accessible groups.
            Task { @MainActor [weak self] in self?.labelPane() }
        }

        private func labelPane() {
            guard host != nil else { return }
            var current: (any NSAccessibilityProtocol)? = self
            // Only the group directly owned by a split is ours to name.
            for _ in 0..<8 {
                guard let item = current,
                    let parent = item.accessibilityParent() as? any NSAccessibilityProtocol
                else { return }
                if parent.accessibilityRole() == .splitGroup {
                    if item.accessibilityRole() == .group, item.accessibilityLabel()?.isEmpty != false {
                        item.setAccessibilityLabel(name)
                    }
                    return
                }
                current = parent
            }
        }
    }

    func makeNSView(context: Context) -> Marker {
        let marker = Marker()
        marker.name = name
        return marker
    }

    func updateNSView(_ marker: Marker, context: Context) {}
}
