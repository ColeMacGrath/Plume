import SwiftUI

/// One shelf icon drawn at its maximum size with a top inner highlight.
struct ShelfIcon: View {
    /// Sample site represented by this icon.
    let site: ShelfSample
    /// Length of the icon's side in points.
    let side: Double
    /// Whether the pointer is pressing down on this icon.
    let isPressed: Bool

    var body: some View {
        ShelfTile(site: site, side: side)
            .brightness(isPressed ? -0.15 : 0)
    }
}
