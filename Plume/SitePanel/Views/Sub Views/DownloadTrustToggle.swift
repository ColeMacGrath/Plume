import SwiftUI

/// The switch that lets one website save files without a question, and takes that back.
struct DownloadTrustToggle: View {
    /// The page whose site is shown.
    let page: PageNavigation
    /// The choices of its space or private window.
    let trust: DownloadTrust
    /// The verified site.
    let site: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.compact) {
            Toggle(
                "Save files without asking",
                isOn: Binding(
                    get: { trust.allows(site) },
                    set: { allow in
                        guard page.secureSite == site, page.showingScripts else { return }
                        trust.set(site, allow: allow)
                    })
            )
            .disabled(!trust.ready || trust.saving || trust.full && !trust.allows(site))
            .accessibilityIdentifier("site-downloads")
            if trust.failedSite == site {
                Text("Couldn’t save this change. Try again.")
            } else if trust.allows(site) {
                Text("Apps, installers and scripts still ask.").font(Theme.note)
            }
        }
        .task { await trust.prepare() }
    }
}

#if DEBUG
    #Preview {
        let page = PageNavigation()
        DownloadTrustToggle(page: page, trust: DownloadTrust(read: { ["birds.example"] }), site: "birds.example")
            .toggleStyle(.switch)
            .padding()
    }
#endif
