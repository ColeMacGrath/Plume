import SwiftUI

/// Watches the size of the window, its safe areas, the side the system gives to bars, and the fold of iPhone Duo.
struct WindowReader: View {
    /// The window.
    let stage: Stage

    var body: some View {
        if #available(iOS 27.1, *) {
            FoldingWindowReader(stage: stage)
        } else {
            Color.clear.onGeometryChange(for: BarGeometry.self) { proxy in
                BarGeometry(window: proxy)
            } action: {
                stage.resize(to: $0)
            }
        }
    }
}
