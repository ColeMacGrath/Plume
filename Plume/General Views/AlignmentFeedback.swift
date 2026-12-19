import AppKit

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
        guard !crossed, value.isFinite, value >= 0.5 else { return false }
        crossed = true
        return true
    }

    /// Requests one general tap at the boundary between the page and the grid.
    static func pinch() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }

    /// Requests one system alignment tap at the point of a user gesture.
    static func tap() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
