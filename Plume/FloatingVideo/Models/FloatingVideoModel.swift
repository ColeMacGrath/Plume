import AppKit

/// Stores the ordinary window's placement for a single compact presentation.
final class FloatingVideoModel {
    private weak var window: NSWindow?
    private var original: NSRect = .zero
    private var level: NSWindow.Level = .normal
    private var minimum: NSSize = .zero
    private var target: CGRect?

    /// The smallest useful size with native controls and a readable authority.
    static let size = CGSize(width: 456, height: 257)

    /// Computes the corner position relative to the screen containing the player.
    ///
    /// - Parameter screen: The display's visible rectangle, excluding the Dock and menu bar.
    /// - Returns: The compact window's frame or nil on a smaller display.
    static func corner(_ screen: CGRect) -> CGRect? {
        guard screen.width >= size.width + 32, screen.height >= size.height + 32 else { return nil }
        return CGRect(x: screen.maxX - size.width - 16, y: screen.minY + 16, width: size.width, height: size.height)
    }

    /// Moves the existing window once, without borrowing a second copy of its web view.
    ///
    /// - Parameter host: The verified playback window.
    /// - Returns: Whether the presentation could be started.
    func enter(_ host: NSWindow) -> Bool {
        guard window == nil, host.isKeyWindow, host.attachedSheet == nil, !host.styleMask.contains(.fullScreen),
            let visible = host.screen?.visibleFrame, let target = Self.corner(visible),
            host.makeFirstResponder(nil)
        else { return false }
        original = host.frame
        level = host.level
        minimum = host.contentMinSize
        window = host
        self.target = target
        return true
    }

    /// Moves once after compact mode has replaced the ordinary minimum size.
    ///
    /// - Parameter still: Whether to suppress the system move animation.
    func position(still: Bool) {
        guard let window, let target else { return }
        self.target = nil
        window.contentMinSize = Self.size
        window.level = .floating
        window.setFrame(target, display: true, animate: !still)
    }

    /// Restores the prior window placement when the tab, player or permission goes away.
    ///
    /// - Parameter still: Whether to suppress the system move animation.
    func restore(still: Bool) {
        guard let window else { return }
        self.window = nil
        target = nil
        window.level = level
        window.contentMinSize = minimum
        if !window.styleMask.contains(.fullScreen) {
            window.setFrame(original, display: true, animate: !still)
        }
    }
}
