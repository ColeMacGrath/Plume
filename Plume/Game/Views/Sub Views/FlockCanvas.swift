import MetalKit
import SwiftUI

/// Shows what ``FlockRenderer`` draws.
///
/// SwiftUI has no view for a Metal draw loop, so this is the smallest possible bridge to one. It takes no input. While
/// the game isn't running the loop is off and the view draws only when something changes.
struct FlockCanvas {
    /// The renderer, which outlives this view.
    let renderer: FlockRenderer
    /// The perspective for the current window.
    let field: FlockField
    /// Whether the game is running.
    let isPlaying: Bool

    /// Prepares a view that never keeps more memory than one color picture for each frame in flight.
    private func makeView() -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.delegate = renderer
        return view
    }

    private func update(_ view: MTKView, _ environment: EnvironmentValues) {
        renderer.field = field
        renderer.isDark = environment.colorScheme == .dark
        renderer.isContrasty = environment.colorSchemeContrast == .increased
        renderer.isCalm = environment.accessibilityReduceMotion
        let pixels = field.pixels(scale: environment.displayScale)
        if view.drawableSize != pixels { view.drawableSize = pixels }
        view.preferredFramesPerSecond = ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60
        view.enableSetNeedsDisplay = !isPlaying
        view.isPaused = !isPlaying
    }
}

#if os(macOS)
    extension FlockCanvas: NSViewRepresentable {
        func makeNSView(context: Context) -> MTKView { makeView() }

        func updateNSView(_ view: MTKView, context: Context) {
            update(view, context.environment)
            if !isPlaying { view.needsDisplay = true }
        }
    }
#else
    // plume-allow: SwiftUI offers no Metal draw loop. This hosts one MTKView without any behavior of its own.
    extension FlockCanvas: UIViewRepresentable {
        func makeUIView(context: Context) -> MTKView {
            let view = makeView()
            view.isUserInteractionEnabled = false
            return view
        }

        func updateUIView(_ view: MTKView, context: Context) {
            update(view, context.environment)
            if !isPlaying { view.setNeedsDisplay() }
        }
    }
#endif
