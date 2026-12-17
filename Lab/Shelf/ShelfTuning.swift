import Foundation

/// The sizes and timing that control how shelf icons grow and follow the pointer.
nonisolated struct ShelfTuning: Equatable, Sendable {
    /// The length of an icon's side when the pointer is elsewhere, in points.
    var rest = 62.0
    /// The peak side length in points, adjustable independently of the resting size.
    var largest = 70.0
    /// The horizontal space between adjacent icons, in points.
    var gap = 14.0
    /// The distance over which neighboring icons still grow, measured on the shelf at rest, in points.
    var reach = 176.0
    /// The time constant with which the shelf follows the pointer, in milliseconds.
    var following = 28.0
    /// The time constant with which icons grow and shrink, in milliseconds.
    var growing = 55.0
}
