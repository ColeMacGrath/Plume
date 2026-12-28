import SwiftUI

/// The inside of a layer.
///
/// A group places its parts with ``SketchLayout`` again.
struct SketchContent: View {
    /// The marks, handwriting or smaller layers to draw.
    let content: SketchLayer.Content
    /// The part of the drawing that this layer covers.
    let bounds: CGRect

    var body: some View {
        switch content {
        case .marks(let marks): SketchMarks(marks: marks, bounds: bounds)
        case .handwriting(let marks, let delay): SketchHandwriting(marks: marks, delay: delay, bounds: bounds)
        case .layers(let layers):
            SketchLayout(space: bounds) {
                ForEach(layers.indices, id: \.self) { SketchPart(layer: layers[$0]) }
            }
        }
    }
}
