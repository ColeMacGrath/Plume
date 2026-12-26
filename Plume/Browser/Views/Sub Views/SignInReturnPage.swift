import SwiftUI

/// The end of a sign-in for an app on this Mac, shown in place of the website that would keep waiting.
struct SignInReturnPage: View {
    /// Whether the app received its answer.
    let result: SignInReturn
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        theme.surface.overlay {
            switch result {
            case .delivered:
                ContentUnavailableView(
                    "Sign-in sent to the app", systemImage: "checkmark.circle",
                    description: Text("Go back to the app to finish. You can close this page."))
            case .declined:
                ContentUnavailableView(
                    "Nothing was sent to the app", systemImage: "hand.raised",
                    description: Text("Close this page and start signing in again from the app."))
            case .unanswered:
                ContentUnavailableView(
                    "The app didn’t answer", systemImage: "app.dashed",
                    description: Text("Close this page and start signing in again from the app."))
            case .blocked:
                ContentUnavailableView("Couldn’t return to the app", systemImage: "network.slash", description: reason)
            }
        }
        .foregroundStyle(theme.ink)
    }

    private var reason: Text {
        #if PLUME_STORE
            Text("Pages open after you decide about your saved proxy rules.")
        #else
            Text("Your proxy rules don’t allow connections to this Mac.")
        #endif
    }
}

#if DEBUG
    #Preview("Delivered") { SignInReturnPage(result: .delivered) }
    #Preview("Declined") { SignInReturnPage(result: .declined) }
    #Preview("Unanswered") { SignInReturnPage(result: .unanswered) }
    #Preview("Blocked") { SignInReturnPage(result: .blocked) }
#endif
