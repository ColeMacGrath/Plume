import SwiftUI

/// A site's icon on the shelf.
struct GenieIcon: View {
    /// The site.
    let site: GenieSite
    /// The length of a side.
    ///
    /// The corners are 28% of it.
    let side: Double
    /// Whether to draw the subtle 1 pt inner highlight along the top edge.
    var hasTopHighlight = false

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .circular)
            .fill(site.color.shadow(.inner(color: .white.opacity(hasTopHighlight ? 0.35 : 0), radius: 0, y: 1)))
            .overlay {
                Image(systemName: site.symbol).font(.system(size: side * 0.36, weight: .medium)).foregroundStyle(.white)
            }
            .frame(width: side, height: side)
    }
}
