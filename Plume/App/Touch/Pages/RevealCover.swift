import SwiftUI

/// The old page behind the opening circle, for changes inside one tab.
struct RevealCover: View {
    /// The circle.
    let reveal: Reveal
    /// The window.
    let stage: Stage

    var body: some View {
        switch reveal.old {
        case .picture(let picture, let rect):
            SnapshotView(picture: picture).modifier(CoverPlace(rect: rect, isHalf: rect.size != stage.pageArea.size))
        case .start(let rect):
            SpaceStartPage(stage: stage).modifier(CoverPlace(rect: rect, isHalf: rect.size != stage.pageArea.size))
        case .tab, .grid, .pane: EmptyView()
        }
    }
}
