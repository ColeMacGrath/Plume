import CoreGraphics

/// The shape of one destination in the sidebar.
enum TabStyle {
    /// An icon with its name on a line of its own.
    case row
    /// A pinned icon beside others in the full sidebar.
    case tile
    /// An icon in the rail.
    case rail
}
