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

    var body: some View {
        VStack(spacing: 0) {
            SignInHeader(page: browser.navigation, host: host, temporary: temporary, cancel: cancel)
            BrowserView(model: browser) {
                if let question = browser.navigation.panels.question {
                    WebsiteQuestion(item: question, panels: browser.navigation.panels)
                        .id(question.id)
                }
            }
        }
        .privacySensitive()
        .frame(minWidth: Theme.commandWidth, minHeight: Theme.minimum.height)
    }
}
