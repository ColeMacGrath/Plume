import Foundation

/// Closed-form exponential smoothing for the shelf's magnification and pointer tracking.
///
/// Both position and growth close the same share of their remaining distance over equal intervals, so the shelf feels responsive
/// without lagging. Evaluating the exact closed-form solution from the last input timestamp produces identical motion at 60 Hz,
/// 120 Hz, or after a late frame, and can be unit-tested without a display.
nonisolated struct ShelfMotion: Equatable, Sendable {
    /// The shelf's smoothed position and magnification at a single point in time.
    struct State: Equatable, Sendable {
        /// The horizontal coordinate around which icons magnify, in points.
        var position: Double
        /// The active magnification factor, from 0 at rest to 1 at full growth.
        var growth: Double
    }

    private var origin: State
    private var target: State
    private var began: Date
    private var following = ShelfTuning().following / 1000
    private var growing = ShelfTuning().growing / 1000

    /// Creates a resting motion state centered at the given position.
    ///
    /// - Parameter position: Starting horizontal position in points before any pointer enters.
    init(position: Double) {
        origin = State(position: position, growth: 0)
        target = origin
        began = .distantPast
    }

    /// The timestamp after which the shelf has visually reached its target.
    ///
    /// Beyond this moment, ``state(at:)`` returns the exact target so animations stop cleanly.
    var end: Date {
        let travel = following * Self.constants(abs(target.position - origin.position), until: 0.2)
        let growth = growing * Self.constants(abs(target.growth - origin.growth), until: 0.003)
        return began + max(travel, growth)
    }

    /// Returns the smoothed position and growth at a given timestamp.
    ///
    /// From ``end`` onward, this returns the exact target state without exponential drift.
    ///
    /// - Parameter moment: The timestamp to evaluate.
    /// - Returns: The shelf's smoothed state at `moment`.
    func state(at moment: Date) -> State {
        guard moment < end else { return target }
        let time = max(moment.timeIntervalSince(began), 0)
        let position =
            following > 0
            ? target.position + (origin.position - target.position) * exp(-time / following)
            : target.position
        let growth =
            growing > 0
            ? target.growth + (origin.growth - target.growth) * exp(-time / growing)
            : target.growth
        return State(position: position, growth: growth)
    }

    /// Transitions smoothly toward full magnification around a new pointer position.
    ///
    /// When the shelf starts from rest, it snaps its horizontal anchor to `position` immediately instead of sliding in from the
    /// previous hover location.
    ///
    /// - Parameters:
    ///   - position: Target horizontal position in points.
    ///   - moment: Timestamp of the input event.
    ///   - tuning: Active time constants in milliseconds.
    /// - Returns: `true` if the target or active trajectory changed; `false` if already heading to or settled at the same state.
    @discardableResult
    mutating func grow(around position: Double, at moment: Date, tuning: ShelfTuning) -> Bool {
        var now = state(at: moment)
        if now.growth < 0.02 { now.position = position }
        return turn(from: now, to: State(position: position, growth: 1), at: moment, tuning: tuning)
    }

    /// Transitions smoothly back to resting size at the current horizontal anchor.
    ///
    /// - Parameters:
    ///   - moment: Timestamp when the pointer left or focus cleared.
    ///   - tuning: Active time constants in milliseconds.
    /// - Returns: `true` if the target or active trajectory changed; `false` if already heading to or settled at rest.
    @discardableResult
    mutating func rest(at moment: Date, tuning: ShelfTuning) -> Bool {
        let now = state(at: moment)
        return turn(from: now, to: State(position: now.position, growth: 0), at: moment, tuning: tuning)
    }

    private mutating func turn(from now: State, to next: State, at moment: Date, tuning: ShelfTuning) -> Bool {
        let nextFollowing = max(tuning.following, 0) / 1000
        let nextGrowing = max(tuning.growing, 0) / 1000
        if now == next && target == next {
            return false
        }
        if moment < end && target == next && following == nextFollowing && growing == nextGrowing {
            return false
        }
        (origin, target, began, following, growing) = (now, next, moment, nextFollowing, nextGrowing)
        return true
    }

    /// Returns how many time constants are required for a distance to decay below a threshold.
    private static func constants(_ distance: Double, until limit: Double) -> Double {
        distance > limit ? log(distance / limit) : 0
    }
}
