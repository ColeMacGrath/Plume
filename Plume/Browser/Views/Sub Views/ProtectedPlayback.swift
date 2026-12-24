import SwiftUI

/// Offers WebKit for a page that Chromium refused protected playback, without covering the page.
///
/// It promises nothing, because WebKit may refuse too and some sites ask only to identify the browser.
struct ProtectedPlayback: View {
    /// The Chromium tab that made the request.
    let browser: BrowserModel
    /// The verified site shown with the offer.
    let site: String

    @State private var opening = false
    @State private var busy = false

    var body: some View {
        QuestionCard(width: Theme.message) {
            VStack(alignment: .leading, spacing: Theme.inset) {
                QuestionHeading(
                    title: "Try this page in WebKit?", symbol: "play.rectangle", site: site, compact: true)
                Text(
                    "This page asked for protected playback, which Chromium in Plume can’t provide. WebKit might play it, but that isn’t certain."
                )
                .font(Theme.body.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                Text(
                    "Some sites ask only to identify your browser. If nothing is failing, you don’t need to switch."
                )
                .fixedSize(horizontal: false, vertical: true)
                Text(
                    busy
                        ? "Finish calls, edits and downloads before reopening this page."
                        : "WebKit requests this page again. Sign-ins and form edits stay with Chromium."
                )
                .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.gap) { choices }
                    VStack(alignment: .leading, spacing: Theme.gap) { choices }
                }
                .buttonStyle(.glass)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Protected playback")
        .accessibilityAction(.escape) { browser.navigation.playback.decline(site) }
        .onAppear {
            let notice = String(localized: "This page asked for protected playback. You can try it in WebKit.")
            AccessibilityNotification.Announcement(notice).post()
        }
    }

    @ViewBuilder private var choices: some View {
        let waiting = opening || !browser.canSwapEngine
        Button("Not Now") { browser.navigation.playback.decline(site) }
        Button("Just Once") { reopen(remember: false) }
            .disabled(waiting)
            .agrees()
            .accessibilityIdentifier("playbackOnce")
        Button("Always for This Site") { reopen(remember: true) }
            .disabled(waiting || !browser.canRememberEngine)
            .agrees()
            .accessibilityIdentifier("playbackAlways")
    }

    private func reopen(remember: Bool) {
        opening = true
        Task {
            let page = browser.navigation
            busy =
                !(await browser.reopenInWebKit(remember: remember) { page.playback.site == site && page.canAnswer() })
            opening = false
        }
    }
}

#if DEBUG
    #Preview("Offer") { ProtectedPlayback(browser: FakePage.website(), site: "birds.example") }
    #Preview("Long") {
        ProtectedPlayback(
            browser: FakePage.website(), site: String(repeating: "subdomain.", count: 16) + "birds.example")
    }
#endif
