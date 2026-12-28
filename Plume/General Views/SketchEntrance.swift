import SwiftUI

/// A movement that brings a part into the drawing once and then stops.
nonisolated struct SketchEntrance {
    /// One stretch of the movement.
    struct Step {
        /// Where the part arrives.
        let motion: SketchMotion
        /// The moment of arrival as a fraction of the whole movement.
        let time: Double
    }

    /// Where the part waits before it moves.
    let start: SketchMotion
    /// The stretches in order.
    ///
    /// The last one leaves the part in the finished drawing.
    let steps: [Step]
    /// How long the movement takes.
    let duration: Double
    /// How long the part waits after the page appears.
    var delay = 0.0
    /// The easing of each stretch.
    var curve = SketchEntrance.settle
    /// The still point of rotation and scale within the part.
    var anchor = UnitPoint.center

    /// The length of each stretch in seconds.
    var stretches: [(motion: SketchMotion, duration: Double)] {
        zip(steps, [0] + steps.map(\.time)).map { step, previous in (step.motion, (step.time - previous) * duration) }
    }

    private static let settle = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.2, y: 0.8), endControlPoint: UnitPoint(x: 0.2, y: 1))
    private static let spring = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.3, y: 1.35), endControlPoint: UnitPoint(x: 0.5, y: 1))

    private init(
        from start: SketchMotion, _ steps: [Step] = [], to end: SketchMotion = .rest, duration: Double,
        delay: Double = 0, curve: UnitCurve = settle, anchor: UnitPoint = .center
    ) {
        self.start = start
        self.steps = steps + [Step(motion: end, time: 1)]
        self.duration = duration
        self.delay = delay
        self.curve = curve
        self.anchor = anchor
    }

    /// Floats in from the left and rocks to a stop.
    static let drift = SketchEntrance(
        from: SketchMotion(x: -70, turn: -3),
        [
            Step(motion: SketchMotion(x: 6, turn: 1.6), time: 0.55),
            Step(motion: SketchMotion(turn: -0.6), time: 0.8),
        ], duration: 1.1, anchor: UnitPoint(x: 0.5, y: 0.9))

    /// Spreads out like a ripple.
    ///
    /// - Parameter delay: The wait before it spreads.
    /// - Returns: The movement.
    static func ripple(delay: Double) -> Self {
        SketchEntrance(from: SketchMotion(width: 0.3, height: 0.3, opacity: 0), duration: 0.9, delay: delay)
    }

    /// Lands like a rubber stamp.
    static let stamp = SketchEntrance(
        from: SketchMotion(turn: 8, width: 1.9, height: 1.9, opacity: 0),
        [Step(motion: SketchMotion(width: 0.94, height: 0.94), time: 0.6)], duration: 0.42, delay: 0.55)

    /// Pops up from behind something.
    ///
    /// - Parameter delay: The wait before it appears.
    /// - Returns: The movement.
    static func peek(delay: Double) -> Self {
        SketchEntrance(
            from: SketchMotion(y: 70), [Step(motion: SketchMotion(y: -5), time: 0.7)], duration: 0.5, delay: delay)
    }

    /// Falls, squashes and stands up.
    ///
    /// - Parameter delay: The wait before it falls.
    /// - Returns: The movement.
    static func plop(delay: Double = 0) -> Self {
        SketchEntrance(
            from: SketchMotion(y: -120, width: 0.9, height: 1.1),
            [
                Step(motion: SketchMotion(width: 1.14, height: 0.82), time: 0.55),
                Step(motion: SketchMotion(width: 0.95, height: 1.06), time: 0.78),
            ], duration: 0.61, delay: delay, anchor: .bottom)
    }

    /// Splashes outward.
    static let splash = SketchEntrance(
        from: SketchMotion(width: 0.15, height: 0.15, opacity: 0),
        [Step(motion: SketchMotion(width: 1.05, height: 1.05), time: 0.7)], duration: 0.5, delay: 0.32)

    /// Closes and opens the eyes once.
    static let blink = SketchEntrance(
        from: .rest, [Step(motion: SketchMotion(height: 0.08), time: 0.5)], duration: 0.16, delay: 1.25,
        curve: .easeInOut)

    /// Comes down like a heavy glass.
    static let lower = SketchEntrance(
        from: SketchMotion(y: -90),
        [Step(motion: .rest, time: 0.6), Step(motion: SketchMotion(y: -5), time: 0.75)], duration: 0.7, delay: 0.25,
        curve: .easeIn)

    /// Drops on a line and swings to a stop.
    static let swing = SketchEntrance(
        from: SketchMotion(y: -190),
        [
            Step(motion: SketchMotion(turn: 13), time: 0.4), Step(motion: SketchMotion(turn: -8), time: 0.6),
            Step(motion: SketchMotion(turn: 3), time: 0.8),
        ], duration: 1.25, delay: 0.1, curve: .easeInOut, anchor: .top)

    /// Breaks away from its other half.
    ///
    /// - Parameter start: Where both halves still touch.
    /// - Returns: The movement.
    static func crack(from start: SketchMotion) -> Self {
        SketchEntrance(from: start, duration: 0.34, delay: 0.55, curve: spring)
    }

    /// Springs off the place where it belongs.
    ///
    /// - Parameters:
    ///   - start: The way back to that place.
    ///   - delay: The wait before it springs off.
    /// - Returns: The movement.
    static func springOff(from start: SketchMotion, delay: Double) -> Self {
        SketchEntrance(from: start, duration: 0.7, delay: delay, curve: spring)
    }

    /// Flies across from the lower left.
    static let fly = SketchEntrance(
        from: SketchMotion(x: -210, y: 90, turn: -26, width: 0.7, height: 0.7), duration: 0.8, delay: 0.1)

    /// Slides in from the right and stops.
    static let approach = SketchEntrance(
        from: SketchMotion(x: 90, opacity: 0), duration: 0.7, delay: 1)

    /// Comes up from below.
    ///
    /// - Parameter delay: The wait before it moves.
    /// - Returns: The movement.
    static func rise(delay: Double = 0) -> Self {
        SketchEntrance(from: SketchMotion(y: 60), duration: 0.58, delay: delay)
    }

    /// Settles a few points higher while it appears.
    static let settleDown = SketchEntrance(from: SketchMotion(y: 18, opacity: 0), duration: 0.5)

    /// Appears.
    static let appear = SketchEntrance(from: SketchMotion(opacity: 0), duration: 0.2, delay: 0.5, curve: .easeOut)

    /// Goes out, like the light of a camera.
    static let goOut = SketchEntrance(
        from: .rest, to: SketchMotion(opacity: 0), duration: 0.2, delay: 0.7, curve: .easeOut)
}
