import SwiftUI

/// Controls WebKit's native adaptation when the system uses dark appearance.
struct SiteColorControls: View {
    /// The active site and its navigation state.
    let page: PageNavigation
    /// Preferences belonging to this space or private window.
    let colors: SiteColors
    /// The trusted top-level authority.
    let site: String

    var body: some View {
        VStack(spacing: Theme.gap) {
            HStack {
                Text("Adapt pages in Dark Mode")
                Spacer()
                Toggle(
                    "Adapt pages in Dark Mode",
                    isOn: Binding {
                        colors.enabled
                    } set: { enabled in
                        if current { colors.setEnabled(enabled) }
                    }
                )
                .accessibilityIdentifier("adaptivePages")
            }
            if colors.enabled {
                HStack {
                    Text("Include this site")
                    Spacer()
                    Toggle(
                        "Include this site",
                        isOn: Binding {
                            colors.adapts(site)
                        } set: { enabled in
                            if current { colors.set(site, adapt: enabled) }
                        }
                    )
                    .accessibilityIdentifier("adaptiveSite")
                }
            }
        }
        .labelsHidden().toggleStyle(.switch).controlSize(.small)
    }

    private var current: Bool {
        page.privacyStore?.colors === colors && page.showingScripts && page.scriptSite == site
    }
}
