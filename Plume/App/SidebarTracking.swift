import AppKit
import SwiftUI

/// Observes the edge of one window without intercepting document clicks.
struct SidebarTracking: NSViewRepresentable {
    /// Whether to expose this window's real title-bar controls.
    let controls: Bool
    /// How far the temporary panel extends from the window’s edge.
    var reach = Theme.sidebar + Theme.inset
    /// Changes to the narrow activation strip.
    let edge: (Bool) -> Void
    /// Changes to the larger panel area.
    let panel: (Bool) -> Void
    /// Registers the hosting window for ordinary space actions.
    var register: ((NSWindow) -> Void)? = nil

    /// Creates a transparent tracking surface.
    ///
    /// - Parameter context: The current SwiftUI context.
    /// - Returns: A view that never takes input focus.
    func makeNSView(context: Context) -> Surface { Surface() }

    /// Refreshes the callbacks and the window controls without rebuilding the tracking areas.
    ///
    /// - Parameters:
    ///   - view: The current window’s tracking surface.
    ///   - context: The current SwiftUI context.
    func updateNSView(_ view: Surface, context: Context) {
        view.owner = self
    }

    /// Listens for two boundary crossings, without monitoring every mouse movement.
    final class Surface: NSView {
        /// The current callbacks, replaced on every SwiftUI update.
        var owner: SidebarTracking? {
            didSet {
                if oldValue?.controls != owner?.controls { updateButtons() }
                if let oldValue, oldValue.reach != owner?.reach { updateTrackingAreas() }
                if let host { owner?.register?(host) }
            }
        }
        private weak var host: NSWindow?
        private var strip: NSTrackingArea?
        private var region: NSTrackingArea?
        private var hiddenButtons: [NSButton] = []

        /// Lets the controls or the page receive every click.
        ///
        /// - Parameter point: The position being tested.
        /// - Returns: Always nil because tracking needs no hit target.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Restores the previous window's buttons before changing windows.
        ///
        /// - Parameter newWindow: The next window, or nil when leaving the hierarchy.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            restoreButtons()
            host = newWindow
            super.viewWillMove(toWindow: newWindow)
        }

        /// Applies the current sidebar presentation to the new window's controls.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let host { owner?.register?(host) }
            updateButtons()
        }

        private func restoreButtons() {
            for button in hiddenButtons { button.isHidden = false }
            hiddenButtons.removeAll()
        }

        private func updateButtons() {
            guard let window = host else { return }
            guard owner?.controls == false else { restoreButtons(); return }
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                if let button = window.standardWindowButton(kind), !button.isHidden {
                    hiddenButtons.append(button)
                    button.isHidden = true
                }
            }
        }

        /// Rebuilds the activation and retention areas to match the current height.
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let strip { removeTrackingArea(strip) }
            if let region { removeTrackingArea(region) }
            strip = track(Theme.edge)
            region = track(owner?.reach ?? Theme.sidebar + Theme.inset)
        }

        private func track(_ width: CGFloat) -> NSTrackingArea {
            let area = NSTrackingArea(
                rect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
                options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
            addTrackingArea(area)
            return area
        }

        /// Tracks arrival in the panel and ignores drags across its activation edge.
        ///
        /// - Parameter event: The tracking event identifying the area entered.
        override func mouseEntered(with event: NSEvent) {
            if event.trackingArea === region { owner?.panel(true) }
            if event.trackingArea === strip && NSEvent.pressedMouseButtons == 0 {
                owner?.edge(true)
            }
        }

        /// Cancels a pending reveal or reports departure from the whole panel.
        ///
        /// - Parameter event: The tracking event identifying the area left.
        override func mouseExited(with event: NSEvent) {
            if event.trackingArea === region { owner?.panel(false) }
            if event.trackingArea === strip { owner?.edge(false) }
        }
    }
}

#if DEBUG
    #Preview { SidebarTracking(controls: true, edge: { _ in }, panel: { _ in }) }
#endif
