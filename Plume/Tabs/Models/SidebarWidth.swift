import CoreGraphics
import Observation

/// The full sidebar’s width in one window.
///
/// It stands apart from ``SidebarPresentation`` so a drag redraws only the panel’s frame and the page’s edge.
@Observable final class SidebarWidth {
    /// The width under the pointer during a drag, and the same as ``resting`` afterwards.
    private(set) var live = Theme.sidebar
    /// The width when the last change ended.
    private(set) var resting = Theme.sidebar
    /// Whether the header has less room than at the standard width.
    ///
    /// It changes only when a drag crosses that width.
    private(set) var narrow = false
    /// The widest sidebar that leaves the page its minimum room.
    @ObservationIgnored private(set) var limit = Theme.sidebarRange.upperBound

    /// Whether the chosen width no longer fits the window.
    var crowded: Bool { resting > limit }

    /// Moves a width into the allowed range.
    ///
    /// - Parameters:
    ///   - width: The proposed width, possibly not finite.
    ///   - limit: The widest value that fits now.
    /// - Returns: Whole points, or the standard width for a value that isn’t finite.
    static func clamped(_ width: CGFloat, limit: CGFloat = Theme.sidebarRange.upperBound) -> CGFloat {
        guard width.isFinite else { return Theme.sidebar }
        let range = Theme.sidebarRange
        return max(range.lowerBound, min(width.rounded(), limit, range.upperBound))
    }

    /// Calculates the widest sidebar for a window.
    ///
    /// - Parameter window: The width of the window’s content.
    /// - Returns: At most the largest sidebar. It stops changing in wide windows.
    nonisolated static func limit(in window: CGFloat) -> CGFloat {
        min(Theme.sidebarRange.upperBound, window - Theme.document)
    }

    /// Records how much room the window has.
    ///
    /// - Parameter value: The result of ``limit(in:)``.
    func fit(_ value: CGFloat) { limit = value }

    /// Follows the pointer without ending the change.
    ///
    /// - Parameter edge: The proposed width.
    func follow(_ edge: CGFloat) {
        let next = Self.clamped(edge, limit: limit)
        guard live != next else { return }
        live = next
        if narrow != (next < Theme.sidebar) { narrow.toggle() }
    }

    /// Ends a change at the current width.
    func settle() { if resting != live { resting = live } }

    /// Drops a change and goes back to the width from before it.
    func restore() { follow(resting) }

    /// Applies a finished width at once.
    ///
    /// - Parameter width: The width to use, moved into the allowed range.
    func set(_ width: CGFloat) {
        follow(Self.clamped(width))
        settle()
    }
}
