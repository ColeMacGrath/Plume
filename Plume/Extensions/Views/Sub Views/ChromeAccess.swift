import SwiftUI

/// Explains what a Chrome extension can do, in the person’s words before Chrome’s own names.
struct ChromeAccess: View {
    /// The extension to describe.
    let details: ChromeExtension
    /// Whether to name every permission, as a question about them must.
    var complete = false

    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if details.sites.contains(where: ChromeExtension.isEverywhere) {
                Label("Read and change every website you open in Chromium", systemImage: "globe")
            } else if !details.sites.isEmpty {
                Label("Read and change pages on", systemImage: "globe")
                LazyVStack(alignment: .leading, spacing: Theme.gap) {
                    ForEach(details.sites, id: \.self) { site in
                        Text(verbatim: site).font(.callout.monospaced()).textSelection(.enabled)
                            .padding(.leading, Theme.margin)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Sites")
            }
            let sensitive = details.permissions.sorted().compactMap { name in
                Self.description(name).map { (name: name, text: $0) }
            }
            ForEach(sensitive, id: \.name) { item in
                Label(item.text, systemImage: "checkmark.shield")
            }
            // Without words for it, its name is still better than silence.
            let others = details.permissions.filter { name in
                Self.description(name) == nil && (complete || !ChromeExtension.harmless.contains(name))
            }
            ForEach(others, id: \.self) { name in
                Label {
                    Text(verbatim: name).font(.callout.monospaced())
                } icon: {
                    Image(systemName: "checkmark.shield")
                }
            }
            if details.sites.isEmpty, sensitive.isEmpty, others.isEmpty {
                Label("No special access", systemImage: "checkmark.shield")
            }
            ForEach(details.withheld, id: \.self) { name in
                Label(Self.withheld(name), systemImage: "nosign").foregroundStyle(theme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Describes a permission that reaches something private.
    ///
    /// Chrome also leaves the harmless ones out of its own question.
    ///
    /// - Parameter permission: The name in the manifest.
    /// - Returns: A short explanation, or nil for one without private reach.
    static func description(_ permission: String) -> LocalizedStringKey? {
        switch permission {
        case "activeTab": "Read the page you’re on when you choose it"
        case "bookmarks": "Read and change Chromium’s own bookmarks"
        case "browsingData": "Delete Chromium browsing data"
        case "clipboardRead": "Read what you copy"
        case "cookies": "Read and change cookies on allowed sites"
        case "declarativeNetRequest", "declarativeNetRequestWithHostAccess", "webRequest", "webRequestBlocking":
            "Block or redirect network requests"
        case "desktopCapture", "tabCapture", "pageCapture": "Capture the contents of pages"
        case "downloads": "Manage Chromium downloads"
        case "geolocation": "Ask for your location"
        case "history", "sessions", "topSites": "Read and change Chromium’s own history"
        case "identity": "Ask who you are signed in as"
        case "notifications": "Show notifications"
        case "clipboardWrite": "Replace what you copy"
        case "declarativeNetRequestFeedback", "tabs", "webNavigation": "See the addresses of your Chromium tabs"
        case "userScripts": "Run scripts you add, only after you allow it in Settings"
        default: nil
        }
    }

    private static func withheld(_ permission: String) -> LocalizedStringKey {
        switch permission {
        case "management": "Plume keeps it from managing your other extensions"
        default: "Plume keeps it from reaching other apps on this Mac"
        }
    }
}
