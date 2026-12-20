import SwiftUI

/// Names every active resource and keeps revocation visible when space is tight.
struct PermissionIndicators: View {
    /// The currently visible document.
    let page: PageNavigation
    /// Whether the floating badge needs only the symbol and spoken name.
    var iconsOnly = false
    /// Cancels current access and clears remembered choices for this site.
    let reset: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.space) {
                resources
                resetButton
            }
            VStack(alignment: .leading, spacing: Theme.gap) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.space) { resources }
                    VStack(alignment: .leading, spacing: Theme.compact) { resources }
                }
                resetButton
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(1)
    }

    @ViewBuilder private var resources: some View {
        if page.locationSite != nil { indicator("Location allowed", symbol: "location.fill") }
        if page.screenAccess { indicator("Screen access", symbol: "rectangle.on.rectangle") }
        if page.camera { indicator("Camera on", symbol: "video.fill") }
        if page.microphone { indicator("Microphone on", symbol: "mic.fill") }
    }

    @ViewBuilder private func indicator(_ title: LocalizedStringKey, symbol: String) -> some View {
        if iconsOnly {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        } else {
            HStack(spacing: Theme.gap) {
                Image(systemName: symbol).accessibilityHidden(true)
                Text(title)
                    .font(theme.dark ? .body.weight(.medium) : Theme.body.weight(.bold))
                    .foregroundStyle(theme.ink)
                    .padding(Theme.compact)
                    .background(theme.surface)
            }
        }
    }

    private var resetButton: some View {
        Button("Reset site permissions", action: reset)
            .buttonBorderShape(.capsule)
            .foregroundStyle(theme.ink)
    }
}
