import AppKit
import SwiftUI

/// The system’s window controls, hosted in either sidebar header.
struct SidebarWindowButtons: NSViewRepresentable {
    /// Creates a row that receives its window when AppKit installs it.
    ///
    /// - Parameter context: The current SwiftUI context.
    /// - Returns: A host for the system buttons.
    func makeNSView(context: Context) -> Row { Row() }

    /// Leaves layout to AppKit when SwiftUI changes the available space.
    ///
    /// - Parameters:
    ///   - row: The window’s installed controls.
    ///   - context: The current SwiftUI context.
    func updateNSView(_ row: Row, context: Context) {}

    /// Centers the real AppKit button sizes on the sidebar's first line of controls.
    final class Row: NSView {
        /// Keeps the system buttons when a glass change moves the row within its window.
        ///
        /// - Parameter newWindow: The destination, or nil when the row is detached.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let newWindow, subviews.isEmpty {
                for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    if let button = NSWindow.standardWindowButton(kind, for: newWindow.styleMask) {
                        addSubview(button)
                    }
                }
                needsLayout = true
            }
            for case let button as NSButton in subviews { button.target = newWindow }
        }

        /// Centers the controls vertically using the sizes AppKit chose.
        override func layout() {
            super.layout()
            var x = Theme.indent
            for button in subviews {
                button.setFrameOrigin(NSPoint(x: x, y: (bounds.height - button.frame.height) / 2))
                x += button.frame.width + Theme.gap
            }
        }
    }
}

#if DEBUG
    #Preview { SidebarWindowButtons().frame(width: Theme.trafficLights, height: Theme.header) }
#endif
