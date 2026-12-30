import SwiftUI

/// Catches a new file in the corner of a window whose sidebar is hidden, and shows the sidebar when clicked.
struct DownloadLanding: View {
    /// The window’s downloads.
    let model: DownloadsModel
    /// The number of files that landed.
    let landings: Int
    /// Shows the sidebar over the page.
    let action: () -> Void
    @Environment(\.appearsActive) private var active
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let solid = opaque || theme.increased || !active
        Button(action: action) {
            DownloadRing(model: model, side: Theme.row)
                .frame(width: Theme.landing, height: Theme.landing)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .background(solid ? theme.surface : .clear, in: .circle)
        .glassEffect(solid ? .identity : .regular.tint(theme.tint).interactive(), in: .circle)
        .modifier(LandingBump(landings: landings, strength: 0.4))
        .accessibilityLabel("Downloads")
        .accessibilityHint("Shows the sidebar")
        .accessibilityIdentifier("downloadLanding")
        .help("Downloads")
    }
}

#if DEBUG
    #Preview { DownloadLanding(model: DownloadsModel.example(), landings: 0) {}.padding() }
#endif
