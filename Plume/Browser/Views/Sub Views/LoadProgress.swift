import SwiftUI

/// A narrow line at the document edge that moves only when WebKit reports progress.
struct LoadProgress: View {
    /// The current page's loading state.
    let status: PageNavigation
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let progress = status.progress {
            GeometryReader { proxy in
                let width = proxy.size.width * min(1, max(0, progress))
                let ink = theme.increased ? theme.ink : theme.accent
                Capsule()
                    .fill(ink)
                    .frame(width: width, height: Theme.hair)
                    .overlay(alignment: .trailing) {
                        if !theme.increased {
                            LinearGradient(colors: [ink, theme.ink], startPoint: .leading, endPoint: .trailing)
                                .frame(width: min(width, Theme.outer))
                                .clipShape(Capsule())
                        }
                    }
                    .animation(still ? nil : .easeOut(duration: Theme.loadStep), value: progress)
            }
            .frame(height: Theme.hair)
            .padding(.bottom, Theme.rule)
            .background(theme.surface)
            .allowsHitTesting(false)
            .accessibilityRepresentation {
                ProgressView(value: progress)
                    .accessibilityLabel(Text("Page loading", comment: "Progress of the current navigation."))
                    .accessibilityIdentifier("pageLoadProgress")
            }
        }
    }
}

#if DEBUG
    #Preview { LoadProgress(status: PageNavigation()) }
    #Preview("Loading") { LoadProgress(status: FakePage.website(progress: 0.45).navigation) }
#endif
