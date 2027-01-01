import SwiftUI

/// Lets many pinned sites scroll by themselves, so the tabs below them stay in reach of a finger.
///
/// Pins that fit keep their full size and scroll with the list around them, like on the Mac.
struct ScrollingPins: ViewModifier {
    /// The share of the list that the pins can take.
    private nonisolated static let share = 0.4
    @State private var whole: CGFloat?
    @State private var fits = true

    /// The tallest place for the pins, never less than two rows of tiles.
    private nonisolated static func most(of list: CGFloat, tile: CGFloat) -> CGFloat {
        max(list * share, 2 * tile + Theme.tileGap)
    }

    func body(content: Content) -> some View {
        let whole = whole, tile = Theme.tile
        ScrollView {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { self.whole = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDisabled(fits)
        // The ring around a selected tile stands a little outside of the pins.
        .scrollClipDisabled(fits)
        .onScrollGeometryChange(for: Bool.self) {
            $0.contentSize.height <= $0.containerSize.height + 1
        } action: {
            fits = $1
        }
        .containerRelativeFrame(.vertical, alignment: .top) { list, _ in
            min(whole ?? .infinity, Self.most(of: list, tile: tile))
        }
    }
}
