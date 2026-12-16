import Foundation

/// One trip of the sheet, in either direction.
///
/// Progress is 0 at the icon and 1 when the sheet fills its place. Everything that is drawn depends only on it, so turning around at any
/// moment can't make the sheet jump. ``GenieTuning/resting(_:)`` does the same for a sheet that is bouncing.
struct GenieFlight: Equatable {
    /// The progress at the start.
    let from: Double
    /// The progress at the end.
    ///
    /// It's a little over 1 when the sheet bounces on arrival.
    let to: Double
    /// When the flight starts.
    let start: Date
    /// How long it takes to go from 0 to 1, in seconds.
    let seconds: Double

    /// How long this flight takes, in seconds.
    var length: Double { abs(to - from) * seconds }

    /// The progress at one moment, which stays at the end once the flight is over.
    func progress(at date: Date) -> Double {
        let moved = max(0, date.timeIntervalSince(start)) / seconds
        return to > from ? min(to, from + moved) : max(to, from - moved)
    }
}
