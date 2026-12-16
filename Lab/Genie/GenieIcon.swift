import SwiftUI

/// A site's icon on the shelf.
struct GenieIcon: View {
    /// The site.
    let site: GenieSite
    /// The length of a side.
    ///
    /// The corners are 28% of it.
    let side: Double

    var body: some View {
        RoundedRectangle(cornerRadius: side * 0.28, style: .circular)
            .fill(site.color)
            .overlay {
                Image(systemName: site.symbol).font(.system(size: side * 0.36, weight: .medium)).foregroundStyle(.white)
            }
            .frame(width: side, height: side)
    }
}
