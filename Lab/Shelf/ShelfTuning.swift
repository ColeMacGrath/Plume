import Foundation

/// The numbers behind the shelf's magnification, initialized to the approved values.
///
/// The defaults match `Design/measurements` and <doc:Look>.
nonisolated struct ShelfTuning: Equatable, Sendable {
    /// The length of an icon's side when the pointer is elsewhere, in points.
    var rest = 62.0
    /// The length of the side of the icon directly under the pointer, in points.
    var largest = 108.0
    /// The horizontal space between adjacent icons, in points.
    var gap = 14.0
    /// The distance over which neighboring icons still grow, measured on the shelf at rest, in points.
    var reach = 176.0
    /// The time constant with which the shelf follows the pointer, in milliseconds.
    var following = 28.0
    /// The time constant with which icons grow and shrink, in milliseconds.
    var growing = 55.0
}
