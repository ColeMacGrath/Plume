#if os(macOS)
    import AppKit
#endif
import CoreGraphics

/// Limits alignment feedback to one crossing per physical pinch.
struct AlignmentFeedback {
    private var crossed = false

    /// Checks the same threshold used to finish the overview.
    ///
    /// - Parameters:
    ///   - value: The native gesture's normalized inward travel.
    ///   - ended: Whether the gesture finished or was cancelled.
    /// - Returns: True once at the first crossing, even if the gesture reverses.
    mutating func crossing(_ value: CGFloat, ended: Bool) -> Bool {
        defer { if ended { crossed = false } }
        return firstCrossing(value.isFinite && value >= 0.5)
    }

    /// Whether releasing at this magnification opens the highlighted card.
    static func opensCard(_ magnification: CGFloat) -> Bool {
        magnification.isFinite && magnification > 1.12
    }

    /// Returns true on the first outward crossing while the fingers are still down.
    ///
    /// The grid owns a fresh gesture state for each spread.
    mutating func spreading(_ magnification: CGFloat) -> Bool {
        firstCrossing(Self.opensCard(magnification))
    }

    private mutating func firstCrossing(_ reached: Bool) -> Bool {
        guard reached, !crossed else { return false }
        crossed = true
        return true
    }

    #if os(macOS)
        /// Requests one general tap at the boundary between the page and the grid.
        static func pinch() {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }

        /// Requests one system alignment tap at the point of a user gesture.
        static func tap() {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    #endif
}
