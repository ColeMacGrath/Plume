import SwiftUI

/// One sample icon on the start page's shelf.
struct SurfaceShelfIcon: Identifiable {
    /// Stable position in the sample shelf.
    let id: String
    /// System symbol displayed on the tile.
    let symbol: String
    /// Tile background color.
    let color: Color
    /// Edge length in points.
    let side: CGFloat
}
