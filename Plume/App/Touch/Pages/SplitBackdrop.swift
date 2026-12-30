import SwiftUI

/// What shows between two pages.
struct SplitBackdrop: View {
    /// The window.
    let stage: Stage

    var body: some View {
        let isOldSplit = stage.reveal?.oldTab.map { stage.browser.split(of: $0) != nil } ?? false
        let isShown = stage.browser.pair != nil || stage.carry != nil || stage.leaving != nil || isOldSplit
        stage.browser.space.color.opacity(0.3).background(.background).opacity(isShown && !stage.isGridShown ? 1 : 0)
    }
}

#if DEBUG
    #Preview {
        TouchPreview { SplitBackdrop(stage: $0) }
    }
#endif
