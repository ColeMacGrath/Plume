import CoreGraphics

/// How much of the sidebar stands beside the page.
enum SidebarSize: String {
    /// The address, the pinned tiles and the names of all tabs.
    case full
    /// One column of icons.
    case rail
    /// Nothing until the pointer rests at the window’s edge.
    case hidden

    /// Calculates the room taken from the page.
    ///
    /// - Parameter full: The width of the full sidebar.
    /// - Returns: The column’s width in points, zero while hidden.
    func column(full: CGFloat) -> CGFloat {
        switch self {
        case .full: full
        case .rail: Theme.rail
        case .hidden: 0
        }
    }

    /// Chooses the size under a dragged edge.
    ///
    /// Each boundary differs by direction, so a hand resting on one never makes the sidebar jump back and forth.
    ///
    /// - Parameter edge: The distance from the window’s leading side, in points.
    /// - Returns: The size to show now.
    func dragged(to edge: CGFloat) -> SidebarSize {
        guard edge.isFinite else { return self }
        switch self {
        case .full: return edge < 40 ? .hidden : edge < 146 ? .rail : .full
        case .rail: return edge > 168 ? .full : edge < 34 ? .hidden : .rail
        case .hidden: return edge > 168 ? .full : edge > 48 ? .rail : .hidden
        }
    }
}
