import SwiftUI

/// The end of a sign-in for an app on this Mac, shown in place of the website that would keep waiting.
struct SignInReturnPage: View {
    /// Whether the app received its answer.
    let result: SignInReturn

    var body: some View {
        ScenePage(scene: scene, title: title) {
            Text(detail)
                .font(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var scene: VaneScene {
        switch result {
        case .delivered: .sent
        case .declined: .declined
        case .unanswered: .unanswered
        case .blocked: .blocked
        }
    }

    private var title: LocalizedStringResource {
        switch result {
        case .delivered: "Sign-in sent to the app"
        case .declined: "Nothing was sent to the app"
        case .unanswered: "The app didn’t answer"
        case .blocked: "Couldn’t return to the app"
        }
    }

    private var detail: LocalizedStringResource {
        switch result {
        case .delivered: "Go back to the app to finish. You can close this page."
        case .declined, .unanswered: "Close this page and start signing in again from the app."
        #if PLUME_STORE
            case .blocked: "Pages open after you decide about your saved proxy rules."
        #else
            case .blocked: "Your proxy rules don’t allow connections to this Mac."
        #endif
        }
    }
}

#if DEBUG
    #Preview("Delivered") { SignInReturnPage(result: .delivered) }
    #Preview("Declined") { SignInReturnPage(result: .declined) }
    #Preview("Unanswered") { SignInReturnPage(result: .unanswered) }
    #Preview("Blocked") { SignInReturnPage(result: .blocked) }
#endif
