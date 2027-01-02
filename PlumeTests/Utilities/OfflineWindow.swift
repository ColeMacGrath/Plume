#if os(macOS)
    import AppKit

    extension NSWindow {
        /// Creates an offscreen fixture without allocating a window server surface until it’s needed.
        ///
        /// The test host can keep a main autorelease pool through many suites. Drain AppKit’s temporary
        /// references locally during setup and teardown, without holding a pool across a suspension.
        /// - Parameters:
        ///   - frame: The size and position the document expects.
        ///   - style: The window decorations required by the fixture.
        /// - Returns: A window owned by the test. Call ``closeFixture()`` when the document is done.
        static func fixture(_ frame: NSRect, style: StyleMask = .borderless) -> NSWindow {
            autoreleasepool {
                let window = NSWindow(contentRect: frame, styleMask: style, backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                return window
            }
        }

        /// Detaches the test document and closes its window after the engine has stopped.
        func closeFixture() {
            autoreleasepool {
                contentView = nil
                close()
            }
        }
    }
#endif
