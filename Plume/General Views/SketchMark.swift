import SwiftUI

/// One shape of a drawing with its paint, measured in the drawing’s own points.
nonisolated struct SketchMark {
    /// The outline before ``transform``.
    var path: Path
    /// The paint inside the outline.
    var fill: SketchPaint?
    /// The paint along the outline.
    var stroke: SketchPaint?
    /// The width of the outline.
    var width: CGFloat = 0
    /// The lengths of dashes and gaps along the outline.
    var dash: [CGFloat] = []
    /// The opacity of the fill and the outline.
    var opacity = 1.0
    /// The only area where the shape is visible, in the same coordinates as the path.
    var window: Path?
    /// Where the shape stands in the drawing.
    var transform = CGAffineTransform.identity

    /// The place of the outline in the drawing, without the width of its line.
    var box: CGRect { path.applying(transform).boundingRect }

    /// The place of everything the mark paints.
    var bounds: CGRect {
        let reach = width / 2 * hypot(transform.a, transform.b) + 1
        return box.insetBy(dx: -reach, dy: -reach)
    }

    /// Moves, turns and scales the mark.
    ///
    /// - Parameters:
    ///   - x: The new horizontal position of the mark’s origin.
    ///   - y: The new vertical position of the mark’s origin.
    ///   - degrees: The clockwise rotation about the origin.
    ///   - scale: The size of the mark, including its line.
    /// - Returns: The mark in its new place.
    func placed(_ x: CGFloat, _ y: CGFloat, turned degrees: Double = 0, scale: CGFloat = 1) -> Self {
        var copy = self
        copy.transform = transform.concatenating(
            CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180).scaledBy(x: scale, y: scale))
        return copy
    }

    /// Paints the mark.
    ///
    /// - Parameters:
    ///   - context: A context measured in the drawing’s points. Its state is unchanged afterwards.
    ///   - theme: The colors of the current appearance.
    @MainActor func draw(in context: GraphicsContext, theme: Theme) {
        var context = context
        context.concatenate(transform)
        context.opacity *= opacity
        if let window { context.clip(to: window) }
        let rect = path.boundingRect
        if let fill { context.fill(path, with: fill.shading(theme, in: rect)) }
        if let stroke {
            context.stroke(
                path, with: stroke.shading(theme, in: rect),
                style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
        }
    }

    /// A filled outline.
    ///
    /// - Parameters:
    ///   - outline: The path in the notation of `Path.description`.
    ///   - fill: The paint inside.
    ///   - edge: The paint along the outline.
    ///   - width: The width of the outline.
    /// - Returns: The mark.
    static func shape(_ outline: String, _ fill: SketchPaint, edge: SketchPaint? = nil, width: CGFloat = 1.5) -> Self {
        SketchMark(path: Path(outline: outline), fill: fill, stroke: edge, width: edge == nil ? 0 : width)
    }

    /// A line with round ends.
    ///
    /// - Parameters:
    ///   - outline: The path in the notation of `Path.description`.
    ///   - stroke: The paint.
    ///   - width: The width of the line.
    /// - Returns: The mark.
    static func line(_ outline: String, _ stroke: SketchPaint, width: CGFloat) -> Self {
        SketchMark(path: Path(outline: outline), stroke: stroke, width: width)
    }

    /// A filled ellipse.
    ///
    /// - Parameters:
    ///   - x: The horizontal center.
    ///   - y: The vertical center.
    ///   - radius: Half the width.
    ///   - height: Half the height.
    ///   - fill: The paint.
    /// - Returns: The mark.
    static func oval(
        _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ height: CGFloat, _ fill: SketchPaint
    ) -> Self {
        SketchMark(
            path: Path(ellipseIn: CGRect(x: x - radius, y: y - height, width: radius * 2, height: height * 2)),
            fill: fill)
    }

    /// A filled circle.
    ///
    /// - Parameters:
    ///   - x: The horizontal center.
    ///   - y: The vertical center.
    ///   - radius: The radius.
    ///   - fill: The paint.
    /// - Returns: The mark.
    static func oval(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ fill: SketchPaint) -> Self {
        oval(x, y, radius, radius, fill)
    }

    /// A line around a circle.
    ///
    /// - Parameters:
    ///   - x: The horizontal center.
    ///   - y: The vertical center.
    ///   - radius: The radius.
    ///   - stroke: The paint.
    ///   - width: The width of the line.
    /// - Returns: The mark.
    static func ring(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ stroke: SketchPaint, width: CGFloat) -> Self {
        ring(x, y, radius, radius, stroke, width: width)
    }

    /// A line around an ellipse.
    ///
    /// - Parameters:
    ///   - x: The horizontal center.
    ///   - y: The vertical center.
    ///   - radius: Half the width.
    ///   - height: Half the height.
    ///   - stroke: The paint.
    ///   - width: The width of the line.
    /// - Returns: The mark.
    static func ring(
        _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ height: CGFloat, _ stroke: SketchPaint, width: CGFloat
    ) -> Self {
        var mark = oval(x, y, radius, height, stroke)
        mark.fill = nil
        mark.stroke = stroke
        mark.width = width
        return mark
    }

    /// A rectangle with rounded corners.
    ///
    /// - Parameters:
    ///   - rect: The bounds.
    ///   - radius: The corner radius.
    ///   - fill: The paint inside.
    ///   - edge: The paint along the outline.
    ///   - width: The width of the outline.
    /// - Returns: The mark.
    static func card(
        _ rect: CGRect, radius: CGFloat, _ fill: SketchPaint?, edge: SketchPaint? = nil, width: CGFloat = 1.5
    ) -> Self {
        SketchMark(
            path: Path(roundedRect: rect, cornerRadius: radius), fill: fill, stroke: edge,
            width: edge == nil ? 0 : width)
    }

    /// Changes one property of a copy.
    ///
    /// - Parameters:
    ///   - property: The property.
    ///   - value: Its new value.
    /// - Returns: The changed copy.
    func with<Value>(_ property: WritableKeyPath<Self, Value>, _ value: Value) -> Self {
        var copy = self
        copy[keyPath: property] = value
        return copy
    }
}

nonisolated extension [SketchMark] {
    /// Moves, turns and scales marks that belong together.
    ///
    /// - Parameters:
    ///   - x: The new horizontal position of their origin.
    ///   - y: The new vertical position of their origin.
    ///   - degrees: The clockwise rotation about the origin.
    ///   - scale: The size of the marks, including their lines.
    /// - Returns: The marks in their new place.
    func placed(_ x: CGFloat, _ y: CGFloat, turned degrees: Double = 0, scale: CGFloat = 1) -> Self {
        map { $0.placed(x, y, turned: degrees, scale: scale) }
    }
}

nonisolated extension Path {
    /// Creates a path from artwork stored in SwiftUI’s own notation.
    ///
    /// - Parameter outline: Text such as `0 0 m 10 0 l h`. A mistake in it leaves the path empty and stops Debug builds.
    init(outline: String) {
        let path = Path(outline)
        assert(path != nil, "Unreadable artwork")
        self = path ?? Path()
    }
}
