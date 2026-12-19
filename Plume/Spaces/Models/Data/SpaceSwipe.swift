import Foundation

/// Recognizes a single horizontal movement without treating vertical scrolling as a switch.
struct SpaceSwipe {
    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var finished = false

    /// Accumulates one trackpad sample.
    ///
    /// - Parameters:
    ///   - dx: Precise horizontal movement.
    ///   - dy: Precise vertical movement.
    /// - Returns: One step when horizontal intent is clear, otherwise zero.
    mutating func advance(dx: CGFloat, dy: CGFloat) -> Int {
        guard !finished else { return 0 }
        x += dx
        y += abs(dy)
        if y > 18 && y > abs(x) { finished = true }
        guard !finished, abs(x) >= 54, abs(x) > 2 * y else { return 0 }
        finished = true
        return x < 0 ? 1 : -1
    }
}
