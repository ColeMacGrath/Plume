import AppKit
import SwiftUI

/// Receives precise horizontal trackpad gestures only over the area it covers, such as the sidebar or a call’s controls.
struct SidebarSwipe: NSViewRepresentable {
    /// A single step sideways, such as toward the next or previous space.
    let advance: (Int) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) { view.advance = advance }

    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    /// A noninteractive hit region for an app-local event monitor.
    final class Surface: NSView {
        /// The current window's switching command.
        var advance: ((Int) -> Void)?
        private var monitor: Any?
        private var swipe: SpaceSwipe?

        /// Leaves pointer input with the visible controls underneath this event monitor.
        ///
        /// - Parameter point: The proposed hit point in the parent view.
        /// - Returns: Always nil because this surface only observes events.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private weak var host: NSWindow?

        /// Stops observing the old window before changing hosts.
        ///
        /// - Parameter newWindow: The destination window, or nil when the view detaches.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            stop()
            host = newWindow
            super.viewWillMove(toWindow: newWindow)
        }

        /// Installs one sidebar scroll monitor while attached to a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard host != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = host, window.isKeyWindow, event.window === window,
                    event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty,
                    event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty
                else { return event }
                if event.phase == .began {
                    swipe = bounds.contains(convert(event.locationInWindow, from: nil)) ? SpaceSwipe() : nil
                }
                if event.phase == .ended || event.phase == .cancelled { swipe = nil }
                if let step = swipe?.advance(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY), step != 0 {
                    advance?(step)
                    return nil
                }
                return event
            }
        }

        /// Removes the app-local observation before the sidebar leaves its window.
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            swipe = nil
        }
    }
}
