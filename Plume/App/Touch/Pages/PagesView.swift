import SwiftUI

/// The pages on screen, with the current one able to shrink into its card.
struct PagesView: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let size = stage.pageWindow.size
        ZStack(alignment: .topLeading) {
            SplitBackdrop(stage: stage)
            ForEach(stage.mounted) { tab in
                PlacedPage(tab: tab, stage: stage)
            }
            if let reveal = stage.reveal, reveal.isCover {
                RevealCover(reveal: reveal, stage: stage)
                    // The system’s copy is a view of its own, so each change needs a new one.
                    .id(reveal.id)
                    .zIndex(1)
            }
            if stage.slidesToNewTab {
                StartPage(stage: stage, tab: nil, window: stage.pageWindow)
                    .frame(width: size.width, height: size.height)
                    .modifier(SlideOffset(stage: stage, isMoving: true, start: size.width + Stage.pageGap))
                    .allowsHitTesting(false)
            }
            SplitDivider(stage: stage).zIndex(3)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: []) { PagesView(stage: $0) }
    }
#endif
