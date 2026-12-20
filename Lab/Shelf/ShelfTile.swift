import SwiftUI

/// A site's icon on the shelf.
struct ShelfTile: View {
    /// The site.
    let site: ShelfSample
    /// The length of a side.
    ///
    /// The corners are 28% of it.
    let side: Double

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .circular)
            .fill(site.color.shadow(.inner(color: .white.opacity(0.35), radius: 0, y: 1)))
            .overlay {
                Image(systemName: site.symbol).font(.system(size: side * 0.36, weight: .medium)).foregroundStyle(.white)
            }
            .frame(width: side, height: side)
    }
}
