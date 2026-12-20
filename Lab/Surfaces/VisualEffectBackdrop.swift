import AppKit
import SwiftUI

/// Wraps an AppKit visual effect view with behind-window blending for comparing standard materials.
struct VisualEffectBackdrop: NSViewRepresentable {
    /// The AppKit material to display.
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.material != material { view.material = material }
        if view.blendingMode != .behindWindow { view.blendingMode = .behindWindow }
        if view.state != .active { view.state = .active }
    }
}
