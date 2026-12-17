import SwiftUI

/// A compact loading indicator confined to the address field.
struct LoadProgress: View {
    /// The current page's loading state.
    let status: PageNavigation

    var body: some View {
        if let progress = status.progress {
            ProgressView(value: progress)
                .progressViewStyle(.linear)
                .accessibilityLabel(Text("Page loading", comment: "Progress of the current navigation."))
        }
    }
}

#if DEBUG
    #Preview { LoadProgress(status: PageNavigation()) }
    #Preview("Loading") { LoadProgress(status: FakePage.website(progress: 0.45).navigation) }
#endif
