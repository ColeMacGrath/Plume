import SwiftUI

/// Chooses whether a space recolors websites in Dark Mode, and says what that costs.
struct PageColorSettings: View {
    /// The space's choice, shared with the site panel.
    let colors: SiteColors
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Dark pages", systemImage: "circle.lefthalf.filled").font(Theme.questionTitle)
            Toggle(
                "Adapt pages in Dark Mode", isOn: Binding(get: { colors.enabled }, set: { colors.setEnabled($0) })
            )
            .accessibilityIdentifier("adaptAllPages")
            Text(
                "Recolors light websites opened with WebKit while your Mac is in Dark Mode. Your Mac works harder as you scroll, and busy pages can run about a fifth slower. Sites with their own dark design don’t need it."
            )
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("Off") { PageColorSettings(colors: SiteColors()).padding() }
    #Preview("On") {
        let colors = SiteColors()
        colors.setEnabled(true)
        return PageColorSettings(colors: colors).padding()
    }
#endif
