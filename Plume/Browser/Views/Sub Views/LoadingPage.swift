import SwiftUI

/// A quiet first-load surface with progress at the document’s upper edge.
struct LoadingPage: View {
    /// The navigation supplying the first document.
    let status: PageNavigation
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        theme.surface
            .overlay(alignment: .top) { LoadProgress(status: status) }
    }
}

#if DEBUG
    #Preview { LoadingPage(status: FakePage.website(progress: 0.35).navigation) }
#endif
