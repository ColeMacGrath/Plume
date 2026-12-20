import AppKit
import SwiftUI

/// Routes window-local tab shortcuts even when a page owns keyboard focus.
struct RecentKeys: NSViewRepresentable {
    /// The visible window's tabs.
    let tabs: TabsModel
    /// The window-local selection in progress.
    let cycle: RecentCycle
    /// False during questions, other presentations and inactive windows.
    let enabled: Bool

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.handle = { event in
            let flags = event.modifierFlags
            if event.type == .keyDown, flags.contains(.command),
                flags.isDisjoint(with: [.option, .shift, .control]),
                let key = event.charactersIgnoringModifiers, key == "w" || key == "W"
            {
                guard enabled, cycle.items.isEmpty, !event.isARepeat else { return nil }
                if !tabs.closeForShortcut() { event.window?.performClose(nil) }
                return nil
            }
            guard enabled else { return event }
            // The last entry in a short tab menu displays its positional shortcut.
            // Preserve Command-9 as a second key without adding a duplicate menu row.
            if event.type == .keyDown, flags.contains(.command), flags.isDisjoint(with: [.option, .shift, .control]),
                event.charactersIgnoringModifiers == "9", tabs.openTabs.count <= 8
            {
                guard cycle.items.isEmpty, !event.isARepeat else { return nil }
                tabs.selectOpenTab(9)
                return nil
            }
            // SwiftUI can miss the modifier release after WebKit yields to the switcher.
            if event.type == .flagsChanged {
                if !flags.contains(.control), !cycle.items.isEmpty { cycle.finish(tabs) }
                return event
            }
            guard flags.isDisjoint(with: [.command, .option]) else { return event }
            if flags.contains(.control), let key = event.charactersIgnoringModifiers,
                key == "\t" || key == "\u{19}"
            {
                cycle.step(tabs, backward: flags.contains(.shift))
                return nil
            }
            if !cycle.items.isEmpty {
                if event.charactersIgnoringModifiers == "\u{1b}" { cycle.cancel() }
                return nil
            }
            return event
        }
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    /// Owns exactly one local observation while installed.
    final class Surface: NSView {
        /// Returns the event unless the switcher handled it.
        var handle: ((NSEvent) -> NSEvent?)?
        private weak var host: NSWindow?
        private var monitor: Any?

        /// Leaves pointer input with the visible controls underneath this event monitor.
        ///
        /// - Parameter point: The proposed hit point in the parent view.
        /// - Returns: Always nil because this surface only observes events.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// Stops observing the old window before changing hosts.
        ///
        /// - Parameter newWindow: The destination window, or nil when the view detaches.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            stop()
            host = newWindow
            super.viewWillMove(toWindow: newWindow)
        }

        /// Installs one recent-tab key monitor while attached to a window.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard host != nil, monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                guard let self, let host, host.isKeyWindow, let handle,
                    event.window === host || event.type == .flagsChanged
                else { return event }
                return handle(event)
            }
        }

        /// Unregisters events when the representing view leaves the window.
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
