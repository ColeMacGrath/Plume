import Foundation

/// The size and horizontal position of every icon for one pointer position.
///
/// This type has no view dependencies so step 3.4 can unit-test the shelf geometry directly.
/// Horizontal coordinates start at the leading edge of the shelf column.
nonisolated struct ShelfLayout: Equatable, Sendable {
    /// One laid-out icon on the shelf.
    struct Icon: Equatable, Sendable {
        /// The icon's leading edge, in points.
        let left: Double
        /// The length of the icon's side, in points.
        let side: Double

        /// The horizontal center of the icon, in points.
        var center: Double { left + side / 2 }
    }

    /// The laid-out icons from leading to trailing.
    let icons: [Icon]
    /// The index of the icon currently under the pointer.
    ///
    /// This value is `nil` when the shelf has no icons.
    let pointed: Int?
    /// The leading edge of the glass plate behind the icons, in points.
    let plateLeft: Double
    /// The width of the glass plate behind the icons, in points.
    let plateWidth: Double

    /// The horizontal padding between the outer icons and the edges of the glass plate, in points.
    static let margin = 18.0

    private let gap: Double

    /// Creates a shelf layout that keeps the icon under the pointer anchored while it grows.
    ///
    /// The pointer's coordinate on the resting shelf decides which icon it belongs to and its fractional offset inside that icon.
    /// Grown icons are placed outward from that anchor so the shelf expands away from the pointer and never slips from under it.
    ///
    /// - Parameters:
    ///   - count: Number of icons on the shelf.
    ///   - pointer: Horizontal pointer position within the column, in points.
    ///   - growth: Magnification factor from `0` (at rest) to `1` (full growth).
    ///   - width: Total width of the shelf column in which the resting shelf is centered, in points.
    ///   - tuning: Sizes, spacing, and reach values.
    init(count: Int, pointer: Double, growth: Double, width: Double, tuning: ShelfTuning) {
        gap = tuning.gap
        let step = tuning.rest + tuning.gap
        guard count > 0,
            tuning.rest.isFinite, tuning.rest > 0,
            tuning.gap.isFinite, tuning.gap >= 0,
            tuning.largest.isFinite, tuning.largest > 0,
            step.isFinite, step > 0,
            pointer.isFinite, width.isFinite
        else {
            (icons, pointed, plateLeft, plateWidth) = ([], nil, width.isFinite ? width / 2 : 0, 0)
            return
        }
        let start = Self.start(count: count, width: width, tuning: tuning)
        // Half a gap on both sides belongs to each icon so there are no dead zones between tiles.
        let edge = start - tuning.gap / 2
        let place = min(max((pointer - edge) / step, 0), Double(count).nextDown)
        let index = Int(place)
        let nearest = edge + place * step
        let clampedGrowth = growth.isFinite ? min(max(growth, 0), 1) : 0

        let sides = (0..<count).map { other in
            let distance = abs(nearest - (start + Double(other) * step + tuning.rest / 2))
            guard tuning.reach.isFinite, tuning.reach > 0, distance < tuning.reach else { return tuning.rest }
            let nearness = pow(cos(.pi * distance / (2 * tuning.reach)), 2)
            return tuning.rest + (tuning.largest - tuning.rest) * clampedGrowth * nearness
        }
        let before = sides[..<index].reduce(0) { $0 + $1 + tuning.gap }
        let within = (place - Double(index)) * (sides[index] + tuning.gap) - tuning.gap / 2
        let anchor = nearest - within
        var left = anchor - before
        let first = left
        icons = sides.enumerated().map { offset, side in
            // Summing earlier widths can move an exact gap midpoint across the pointer.
            if offset == index { left = anchor }
            defer { left += side + tuning.gap }
            return Icon(left: left, side: side)
        }
        pointed = index
        plateLeft = first - Self.margin
        plateWidth = left - tuning.gap - first + 2 * Self.margin
    }

    /// Returns the horizontal center of an icon at rest, in points.
    ///
    /// - Parameters:
    ///   - index: Zero-based index of the icon.
    ///   - count: Total number of icons on the shelf.
    ///   - width: Width of the shelf column, in points.
    ///   - tuning: Sizes and spacing values.
    /// - Returns: The resting center coordinate for the icon.
    static func center(of index: Int, count: Int, width: Double, tuning: ShelfTuning) -> Double {
        start(count: count, width: width, tuning: tuning) + Double(index) * (tuning.rest + tuning.gap) + tuning.rest / 2
    }

    /// Returns the index of the icon covering a horizontal position.
    ///
    /// Each icon owns half the gap on either side. The exact midpoint belongs to the icon on the right.
    ///
    /// - Parameter position: Horizontal coordinate in the shelf column, in points.
    /// - Returns: The matching icon index, or `nil` when the position lies outside the icons.
    func index(at position: Double) -> Int? {
        guard let last = icons.last, position < last.left + last.side + gap / 2 else { return nil }
        return icons.lastIndex { position >= $0.left - gap / 2 }
    }

    /// Returns whether a horizontal position lies within the glass plate bounds.
    ///
    /// - Parameter position: Horizontal coordinate in the shelf column, in points.
    /// - Returns: `true` when the shelf is non-empty and the position falls inside the plate.
    func covers(_ position: Double) -> Bool {
        position >= plateLeft && position <= plateLeft + plateWidth && !icons.isEmpty
    }

    private static func start(count: Int, width: Double, tuning: ShelfTuning) -> Double {
        (width - Double(count) * tuning.rest - Double(count - 1) * tuning.gap) / 2
    }
}
