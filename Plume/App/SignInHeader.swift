import SwiftUI

/// The verified address and the way out of a system sign-in window.
///
/// It updates on its own, so a question or a new address doesn’t rebuild the page below.
struct SignInHeader: View {
    /// The page that supplies the address, any open question and the result.
    let page: PageNavigation
    /// The checked initial authority, shown before the first document.
    let host: String
    /// Whether this authentication uses a fresh, isolated store.
    let temporary: Bool
    /// Cancels only this request.
    let cancel: () -> Void
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        HStack(spacing: Theme.inset) {
            if temporary {
                Label("Private sign-in", systemImage: "theatermasks.fill")
            } else {
                Label("Sign in", systemImage: "person.crop.circle")
            }
            // The result is Plume’s own page. The last website’s address would claim it.
            if page.signInReturn == nil {
                Divider().frame(height: Theme.icon)
                if case .web(let address, let secure) = page.location {
                    if !secure { Text("Not secure") }
                    Text(verbatim: address.authority).lineLimit(1).truncationMode(.head)
                } else {
                    Text(verbatim: host).lineLimit(1).truncationMode(.head)
                }
            }
            Spacer()
            // Escape answers an open question first.
            Button(page.signInReturn == nil ? "Cancel" : "Close", action: cancel)
                .keyboardShortcut(page.panels.question == nil ? .cancelAction : nil)
        }
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Theme.margin)
        .frame(height: Theme.header)
        .background(theme.surface)
        .task(id: page.signInReturn) {
            // Some apps never close the window themselves. Any other result stays, because it says what to do next.
            // VoiceOver needs longer than any fixed time to read this one.
            guard page.signInReturn == .delivered, !voiceOver else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            cancel()
        }
    }
}

#if DEBUG
    #Preview("Sign in") {
        SignInHeader(page: FakePage.website().navigation, host: "auth.example", temporary: false) {}
    }
    #Preview("Private") {
        SignInHeader(page: PageNavigation(), host: "auth.example", temporary: true) {}
    }
#endif
