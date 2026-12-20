import Foundation

/// The sizes that control how shelf icons grow and follow the pointer.
nonisolated struct ShelfTuning: Equatable, Sendable {
    /// The length of an icon's side when the pointer is elsewhere, in points.
    var rest = 62.0
    /// The peak side length in points, adjustable independently of the resting size.
    var largest = 70.0
    /// The horizontal space between adjacent icons, in points.
    var gap = 14.0
    /// The distance over which neighboring icons still grow, measured on the shelf at rest, in points.
    var reach = 176.0
    /// Plate padding on each side of the outer targets, including their half gaps.
    var margin = 18.0

    /// The app shelf fits the shared glass to the full clickable row.
    static let compact = ShelfTuning(margin: 7)

    /// Height of the plate, with six points for the focus ring and open indicator.
    var plateHeight: Double { max(76, largest + 6) }

    /// Insets the image independently of its clickable target as the shelf grows.
    ///
    /// - Parameter side: The current interpolated target size in points.
    /// - Returns: The resting ten-point inset, reduced to seven points at peak magnification.
    func imageInset(for side: Double) -> Double {
        guard largest > rest else { return 10 }
        let fraction = min(1, max(0, (side - rest) / (largest - rest)))
        return 10 - 3 * fraction
    }
}
