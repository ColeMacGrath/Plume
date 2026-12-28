import SwiftUI

/// A decorative drawing at any size, with one short entrance and no movement afterwards.
///
/// The page around it can share a ``SketchMood``, so the drawing answers its main button and pointer.
struct SceneDrawing: View {
    /// The drawing.
    let scene: VaneScene

    var body: some View {
        let layers = scene.layers
        SketchLayout(space: VaneScene.space) {
            ForEach(layers.indices, id: \.self) { SketchPart(layer: layers[$0]) }
        }
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview("Offline") { SceneDrawing(scene: .offline).padding() }
    #Preview("Small") { SceneDrawing(scene: .library).frame(width: 220) }
#endif
