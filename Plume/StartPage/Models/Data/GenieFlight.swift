import Foundation

/// One trip of the sheet, in either direction.
///
/// Progress is 0 at the icon and 1 when the sheet fills its place. Everything that is drawn depends only on it, so turning around at any
/// moment can't make the sheet jump.
struct GenieFlight: Equatable {
    /// The progress at the start.
    let from: Double
    /// The progress at the end.
    let to: Double
    /// When the flight starts.
    let start: Date
    /// How long it takes to go from 0 to 1, in seconds.
    let seconds: Double

    /// How long this flight takes, in seconds.
    var length: Double { abs(to - from) * seconds }

    /// The position at a given instant.
    ///
    /// - Parameter date: The timeline's current timestamp.
    /// - Returns: The bounded progress from the start to the destination.
    func progress(at date: Date) -> Double {
        let moved = max(0, date.timeIntervalSince(start)) / seconds
        return to > from ? min(to, from + moved) : max(to, from - moved)
    }

    /// Reverses from the displayed position, preserving the speed and remaining distance.
    ///
    /// - Parameter date: Time of the interruption.
    /// - Returns: A flight back towards the opposite endpoint.
    func reversed(at date: Date) -> Self {
        Self(from: progress(at: date), to: 1 - to, start: date, seconds: seconds)
    }
}
