import AppKit
import SwiftUI

/// Configures Lab's window transparency and hosts the optional behind-window sample wallpaper window.
///
/// Sample wallpapers live in a separate child `NSWindow` ordered directly behind Lab so `.behindWindow` materials blend against a real
/// WindowServer backdrop instead of switching to `.withinWindow`.
struct WindowTransparencyBridge: NSViewRepresentable {
    /// Which backdrop is shown behind Lab.
    let backdrop: SurfaceBackdrop
    /// Whether dark mode is active.
    let isDark: Bool
    /// Whether Reduce Transparency is active.
    let reduceTransparency: Bool

    func makeNSView(context: Context) -> TransparencyObserverView {
        let view = TransparencyObserverView()
        view.update(backdrop: backdrop, isDark: isDark, reduceTransparency: reduceTransparency)
        return view
    }

    func updateNSView(_ view: TransparencyObserverView, context: Context) {
        view.update(backdrop: backdrop, isDark: isDark, reduceTransparency: reduceTransparency)
    }

    static func dismantleNSView(_ nsView: TransparencyObserverView, coordinator: ()) {
        nsView.restore()
    }
}
