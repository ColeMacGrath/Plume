import SwiftUI

/// The links to Plume’s privacy policy and support page, one row each.
///
/// They open in a tab of Plume. If no tab can take them, the system opens them in the default browser.
struct WebsiteLinks: View {
    /// Opens an address in a tab, and returns false if no window can take one now.
    let open: (WebAddress) -> Bool

    var body: some View {
        ForEach(WebsitePage.allCases, id: \.self) { page in
            if let address = page.address() {
                Link(destination: address.url) {
                    LabeledContent {
                        Image(systemName: "arrow.up.right").accessibilityHidden(true)
                    } label: {
                        // A link takes the space’s color, which is too dark to read on a dark background.
                        Text(page.title).foregroundStyle(Color.primary)
                    }
                    .contentShape(.rect)
                }
                .accessibilityIdentifier("website-\(page.rawValue)")
            }
        }
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let address = WebAddress(url), open(address) else { return .systemAction }
                return .handled
            })
    }
}

#if DEBUG
    #Preview {
        Form { Section { WebsiteLinks { _ in true } } }
            .formStyle(.grouped)
    }
#endif
