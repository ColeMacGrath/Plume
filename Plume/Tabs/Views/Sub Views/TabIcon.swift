import SwiftUI

/// An untrusted website picture confined to a small rounded tile.
struct TabIcon: View {
    /// The picture belonging only to this tab.
    let badge: PageDecoration
    /// The committed authority for a fallback initial.
    let site: String?
    /// The fixed pin caption to use for a missing image.
    var pinTitle: String? = nil
    /// A thumbnail explicitly chosen by the user.
    var artwork: PinArtwork? = nil
    /// The side of the tile, in points.
    var side = Theme.icon

    var body: some View {
        let seed = site?.utf8.prefix(48).reduce(0) { ($0 &* 31) &+ Int($1) } ?? 0
        ZStack {
            if let image = artwork?.image ?? badge.icon {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Theme.tiles[Int(seed.magnitude % UInt(Theme.tiles.count))]
                if let initial = PageDecoration.initial(title: pinTitle ?? badge.title, site: site) {
                    Text(verbatim: initial).lineLimit(1)
                } else {
                    Image(systemName: "doc.text").imageScale(.small)
                }
            }
        }
        .font(side == Theme.icon ? Theme.monogram : .system(size: side * 2 / 3, weight: .bold, design: .rounded))
        .foregroundStyle(Theme.tileInk)
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * Theme.iconRadius / Theme.icon))
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview { TabIcon(badge: PageDecoration(), site: "birds.example") }
#endif
