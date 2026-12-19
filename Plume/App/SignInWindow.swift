import SwiftUI

/// A system sign-in document with no tabs, transfers or editable address.
struct SignInWindow: View {
    /// The single page authorized to finish the request.
    let browser: BrowserModel
    /// The checked initial authority.
    let host: String
    /// Whether this authentication uses a fresh, isolated store.
    let temporary: Bool
    /// Cancels only this request.
    let cancel: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.inset) {
                if temporary {
                    Label("Private sign-in", systemImage: "theatermasks.fill")
                } else {
                    Label("Sign in", systemImage: "person.crop.circle")
                }
                Divider().frame(height: Theme.icon)
                if case .web(let address, let secure) = browser.navigation.location {
                    if !secure { Text("Not secure") }
                    Text(verbatim: address.authority).lineLimit(1).truncationMode(.head)
                } else {
                    Text(verbatim: host).lineLimit(1).truncationMode(.head)
                }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
            .foregroundStyle(theme.ink)
            .padding(.horizontal, Theme.margin)
            .frame(height: Theme.header)
            .background(theme.surface)
            BrowserView(model: browser) { EmptyView() }
        }
        .privacySensitive()
        .frame(minWidth: Theme.commandWidth, minHeight: Theme.minimum.height)
    }
}
