import SwiftUI

/// The start page for the style in use.
struct SpaceStartPage: View {
    /// The window.
    let stage: Stage
    /// Nil for the copy that covers the next page while it opens.
    var tab: TouchTab?

    var body: some View {
        if stage.isMac {
            MacStartPage(stage: stage, tab: tab)
        } else {
            StartPage(stage: stage, tab: tab, window: stage.paneWindow(of: tab ?? stage.browser.tab))
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(sites: [], pins: 4) { SpaceStartPage(stage: $0, tab: $0.browser.tab) }
    }
#endif
