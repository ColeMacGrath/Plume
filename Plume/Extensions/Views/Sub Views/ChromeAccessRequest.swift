import SwiftUI

/// Asks whether an installed Chrome extension may have access that it didn’t ask for when it was added.
struct ChromeAccessRequest: View {
    /// The extension and only the new access.
    let request: ChromeTabs.Request
    /// The icon from the extension’s package.
    let icon: Data?
    /// Receives the person’s decision once.
    let decide: (Bool) -> Void
    @State private var ready = false
    @Environment(\.plumeTheme) private var theme

    private var asked: ChromeExtension {
        ChromeExtension(
            id: request.client.id, name: request.client.name, version: request.client.version, summary: "",
            permissions: request.permissions, sites: request.origins, popup: nil, options: nil, icon: nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            HStack(spacing: Theme.space) {
                ChromeIcon(data: icon)
                Text("“\(request.client.name)” wants more access").font(.headline)
            }
            Text("It could also:").font(.subheadline.weight(.semibold))
            if asked.sites.count > 8 {
                ScrollView {
                    ChromeAccess(details: asked, complete: true).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: Theme.commandHeight / 2)
            } else {
                ChromeAccess(details: asked, complete: true)
            }
            Text("Open Chromium pages reload if you allow it. You can take this back in Settings → Extensions.")
                .font(.callout).foregroundStyle(theme.muted)
            HStack {
                Spacer()
                Button("Don’t Allow", role: .cancel) { decide(false) }.keyboardShortcut(.cancelAction)
                // No default key, and a short pause, so typing or a double-click meant for a page can’t agree.
                Button("Allow and Reload") { decide(true) }.disabled(!ready)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.outer)
        .frame(width: Theme.commandHeight)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("chromeAccessRequest")
        .task {
            try? await Task.sleep(for: .seconds(0.6))
            ready = true
        }
    }
}
