import SwiftUI

/// Watches the window, and the fold and camera side of iPhone Duo.
@available(iOS 27.1, *)
struct FoldingWindowReader: View {
    /// The window.
    let stage: Stage
    @Environment(\.toolbarVerticalEdge) private var edge

    var body: some View {
        GeometryReader { proxy in
            let window = window(proxy)
            Color.clear.onChange(of: window, initial: true) { stage.resize(to: window) }
        }
    }

    private func window(_ proxy: GeometryProxy) -> BarGeometry {
        var window = BarGeometry(window: proxy)
        window.rail = edge
        // The fold is measured inside the safe area, the stage fills the window.
        window.fold = proxy.reservedRegions(kind: .division).first?.frame.offsetBy(
            dx: window.insets.leading, dy: window.insets.top)
        return window
    }
}
