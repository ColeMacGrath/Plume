import AppKit
import SwiftUI

/// The wallpaper behind the window, strongly blurred, with as little tint as readable text allows.
///
/// Liquid Glass blurs a surface this large too little or darkens it too much. The material that macOS made for the
/// background of a full-screen interface keeps the colors, and only an AppKit view can show what lies behind the
/// window with it.
struct StartBackdrop: View {
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        Wallpaper()
            .overlay(theme.startTint)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The system’s view, which draws outside this process.
    private struct Wallpaper: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .fullScreenUI
            view.blendingMode = .behindWindow
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}
