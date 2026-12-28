import SwiftUI

/// The position of a moving part relative to where the finished drawing has it.
@Animatable nonisolated struct SketchMotion: Equatable {
    /// The horizontal distance in the drawing’s points.
    var x = 0.0
    /// The vertical distance in the drawing’s points.
    var y = 0.0
    /// The clockwise rotation in degrees.
    var turn = 0.0
    /// The horizontal scale.
    var width = 1.0
    /// The vertical scale.
    var height = 1.0
    /// The opacity.
    var opacity = 1.0

    /// The finished drawing.
    static let rest = SketchMotion()

    /// Moves the part farther, for artwork drawn at another size.
    ///
    /// - Parameter scale: The factor for both distances.
    /// - Returns: The same motion over the scaled distance.
    func scaled(_ scale: Double) -> Self {
        var copy = self
        copy.x *= scale
        copy.y *= scale
        return copy
    }
}

/// Moves a part without laying it out or drawing it again.
nonisolated struct SketchPose: GeometryEffect {
    /// The current position.
    var motion: SketchMotion
    /// The still point of rotation and scale, as a fraction of the part.
    let pivot: UnitPoint
    /// The width of the part in the drawing’s points, which gives the current scale.
    let width: CGFloat

    var animatableData: SketchMotion.AnimatableData {
        get { motion.animatableData }
        set { motion.animatableData = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let scale = width > 0 ? size.width / width : 1
        let center = CGPoint(x: pivot.x * size.width, y: pivot.y * size.height)
        return ProjectionTransform(
            CGAffineTransform(translationX: center.x + motion.x * scale, y: center.y + motion.y * scale)
                .rotated(by: motion.turn * .pi / 180)
                .scaledBy(x: motion.width, y: motion.height)
                .translatedBy(x: -center.x, y: -center.y))
    }
}
