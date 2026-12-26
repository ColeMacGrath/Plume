import SwiftUI

/// The side of the address on an open iPhone Duo.
///
/// The round buttons stay where the system puts them.
nonisolated enum AddressSide: String {
    /// The two sides.
    case left, right

    /// The same side for a layout.
    var edge: HorizontalEdge { self == .left ? .leading : .trailing }
}
