import SwiftUI

/// One line of a drawing up to the point where the pen is.
nonisolated struct SketchStroke: Shape {
    /// The line.
    ///
    /// Only its outline, width and place count.
    let mark: SketchMark
    /// The area of the drawing that fills this shape.
    let bounds: CGRect
    /// The written part of the line, from 0 to 1.
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard progress > 0, bounds.width > 0 else { return Path() }
        let scale = rect.width / bounds.width
        return mark.path.trimmedPath(from: 0, to: progress)
            .strokedPath(StrokeStyle(lineWidth: mark.width, lineCap: .round, lineJoin: .round))
            .applying(
                mark.transform.concatenating(
                    CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -bounds.minX, y: -bounds.minY)))
    }
}
