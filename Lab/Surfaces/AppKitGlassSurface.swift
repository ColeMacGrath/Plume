import AppKit
import SwiftUI

/// Content inside an AppKit glass effect view, for comparing Liquid Glass styles.
///
/// AppKit only promises to draw the view's `contentView` inside the glass. So the content goes there, and not on top.
struct AppKitGlassSurface<Content: View>: NSViewRepresentable {
    /// The Liquid Glass style (regular or clear).
    let style: NSGlassEffectView.Style
    /// The optional tint applied to the glass.
    let tintColor: NSColor?
    /// Corner curvature in points.
    let cornerRadius: CGFloat
    /// What lies inside the glass.
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = style
        view.tintColor = tintColor
        view.cornerRadius = cornerRadius
        let host = NSHostingView(rootView: content)
        // The glass has the size SwiftUI gives it. The content fills it, and never asks for another one.
        host.sizingOptions = []
        host.setAccessibilityLabel("Glass preview")
        view.contentView = host
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        (view.contentView as? NSHostingView<Content>)?.rootView = content
        if view.style != style { view.style = style }
        if view.tintColor != tintColor { view.tintColor = tintColor }
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
    }
}
