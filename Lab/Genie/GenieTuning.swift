import SwiftUI

/// The numbers the owner tunes by hand.
struct GenieTuning: Equatable {
    /// How long a flight takes, in milliseconds.
    var milliseconds = 520.0
    /// How curved the sides are: 0 is a straight funnel, 1 is the approved curve, 2 is the sharpest.
    var bend = 1.0
    /// How much the sheet bounces off the window's edges when it arrives, from 0 to 1.
    var bounce = 0.0
    /// How many times slower everything goes, for looking closely.
    var slowness = 1.0

    /// How long a flight takes, in seconds, slow motion included.
    var seconds: Double { milliseconds / 1000 * slowness }

    /// How far the edges move back into the window after arriving, as a fraction of the way to the icon.
    ///
    /// - Parameter seconds: The time since the arrival, as if there were no slow motion.
    /// - Returns: 0 without a bounce, before the arrival and after it has settled.
    func rebound(after seconds: Double) -> Double {
        guard bounce > 0, seconds > 0 else { return 0 }
        return max(0, spring.value(target: 0, initialVelocity: kick, time: seconds))
    }

    /// The progress of a sheet without a bounce that looks exactly like a bouncing one.
    ///
    /// A bounce only moves the bottom edge and the sides back a little, and so does the last part of the way in. So a sheet that turns around while it bounces goes
    /// back from there, without a jump.
    ///
    /// - Parameter progress: The progress now, more than 1 while it bounces.
    /// - Returns: The same progress up to 1, and otherwise one between 0.65 and 1.
    func resting(_ progress: Double) -> Double {
        guard progress > 1 else { return progress }
        // The second half of the easing in ``GenieShape``, solved for the time.
        let rebound = min(0.5, rebound(after: (progress - 1) * milliseconds / 1000))
        return 0.3 + 0.7 * (1 - cbrt(2 * rebound) / 2)
    }

    /// How long the bounce takes to settle, in seconds without slow motion.
    var settling: Double {
        bounce > 0 ? spring.settlingDuration(target: 0, initialVelocity: kick, epsilon: 0.001) : 0
    }

    private var spring: Spring { Spring(duration: 0.3, bounce: 0.6 * bounce) }
    private var kick: Double { 1.5 * bounce }
}
