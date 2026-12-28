import SwiftUI

/// Marks that move together, or a group of such parts.
///
/// Still marks belong in as few layers as possible, because every layer keeps its own picture.
nonisolated struct SketchLayer {
    /// What the layer shows.
    enum Content {
        /// Shapes that never move against each other, back to front.
        case marks([SketchMark])
        /// Lines written one after another, as if by hand.
        case handwriting([SketchMark], delay: Double)
        /// Parts that move on their own within this one, back to front.
        case layers([SketchLayer])
    }

    /// How a part answers while the person points at the main button.
    struct Answer {
        /// The position while nobody points at the button.
        var idle = SketchMotion.rest
        /// The position that rehearses the button’s effect.
        var active = SketchMotion.rest
    }

    /// What the layer shows.
    let content: Content
    /// The one movement when the page appears.
    var entrance: SketchEntrance?
    /// The movement while the person points at the main button.
    var answer: Answer?
    /// Whether the layer holds pupils that follow the pointer.
    var watches = false
    /// The opacity of the finished layer as a whole.
    var opacity = 1.0
    /// The place of the finished layer in the drawing.
    let bounds: CGRect
    /// The place of its outlines, which movement turns and scales about.
    private let box: CGRect

    /// Creates a layer from still marks.
    ///
    /// - Parameters:
    ///   - marks: The shapes from back to front.
    ///   - entrance: The one movement when the page appears.
    ///   - answer: The movement while the person points at the main button.
    init(_ marks: [SketchMark], entrance: SketchEntrance? = nil, answer: Answer? = nil) {
        self.init(
            content: .marks(marks), entrance: entrance, answer: answer, bounds: marks.map(\.bounds).union,
            box: marks.map(\.box).union)
    }

    /// Creates a layer from parts that also move on their own.
    ///
    /// - Parameters:
    ///   - layers: The parts from back to front.
    ///   - entrance: The one movement when the page appears.
    ///   - answer: The movement while the person points at the main button.
    init(_ layers: [SketchLayer], entrance: SketchEntrance? = nil, answer: Answer? = nil) {
        self.init(
            content: .layers(layers), entrance: entrance, answer: answer, bounds: layers.map(\.bounds).union,
            box: layers.map(\.box).union)
    }

    private init(content: Content, entrance: SketchEntrance?, answer: Answer?, bounds: CGRect, box: CGRect) {
        self.content = content
        self.entrance = entrance
        self.answer = answer
        self.bounds = bounds
        self.box = box
    }

    /// Creates lines that are written when the page appears.
    ///
    /// - Parameters:
    ///   - marks: The lines in writing order.
    ///   - delay: The wait before the first line.
    /// - Returns: The layer.
    static func written(_ marks: [SketchMark], delay: Double) -> Self {
        SketchLayer(
            content: .handwriting(marks, delay: delay), entrance: nil, answer: nil, bounds: marks.map(\.bounds).union,
            box: marks.map(\.box).union)
    }

    /// The still point for the answer to the main button.
    var answerPivot: UnitPoint { pivot(.center) }

    /// The still point for the entrance, which starts from where the part lies.
    var entrancePivot: UnitPoint { pivot(entrance?.anchor ?? .center, shift: answer?.idle ?? .rest) }

    private func pivot(_ anchor: UnitPoint, shift: SketchMotion = .rest) -> UnitPoint {
        guard bounds.width > 0, bounds.height > 0 else { return .center }
        return UnitPoint(
            x: (box.minX + anchor.x * box.width + shift.x - bounds.minX) / bounds.width,
            y: (box.minY + anchor.y * box.height + shift.y - bounds.minY) / bounds.height)
    }
}

nonisolated private extension [CGRect] {
    var union: CGRect { reduce(.null) { $0.union($1) } }
}
