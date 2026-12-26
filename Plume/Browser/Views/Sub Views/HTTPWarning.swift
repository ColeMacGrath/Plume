import SwiftUI

/// A transport decision for a typed private HTTP address or an eligible failed upgrade.
struct HTTPWarning: View {
    /// The selected document that initiated the secure request.
    let page: PageNavigation
    /// Returns to the previous page or cancels the remaining offer.
    let cancel: () -> Void
    /// The pair of checked destinations attached to that request.
    let offer: HTTPDestination
    @Environment(\.scenePhase) private var phase
    @State private var saving = false
    @State private var pending: String?

    var body: some View {
        RecoveryLayout(
            title: "This connection would be public", symbol: "lock.open.trianglebadge.exclamationmark"
        ) {
            VStack(spacing: Theme.indent) {
                Text(verbatim: QuestionHeading.wrapped(offer.site))
                    .font(Theme.body.bold().monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: offer.site))
                    .accessibilityIdentifier("httpDestination")
                if offer.direct {
                    Text("Others on this network could read or change this page and see what you type.")
                } else if offer.isRouter {
                    Text(
                        "HTTPS didn’t connect. Others on this network could read or change this page and see what you type."
                    )
                } else {
                    Text(
                        "HTTPS didn’t connect. Anyone on the network could read or change this page. Don’t enter passwords or personal information."
                    )
                }
                if offer.isRouter {
                    if page.routerReview != nil {
                        Text("HTTPS stays blocked. This opens a separate HTTP visit.")
                    }
                    if page.sharesLocalSession(with: offer) {
                        Text(
                            "This service can use the same temporary cookies as the current page on this device. JavaScript and live updates are allowed on the displayed port."
                        )
                        .font(Theme.note)
                    } else {
                        Text(
                            "This temporary visit allows JavaScript, live updates and redirects on this address and port. It starts without your cookies."
                        )
                        .font(Theme.note)
                    }
                } else {
                    Text("Plume opens it without your cookies or JavaScript. Redirects stay blocked.")
                        .font(Theme.note)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.space) { choices }.fixedSize()
                    VStack(spacing: Theme.space) { choices }
                }
                .disabled(saving)
                .controlSize(.large)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                if let list = page.httpExceptions {
                    if list.failed {
                        Text("Couldn’t update HTTP exceptions. Check site controls before trying again.")
                    } else {
                        Text("Manage exceptions in Settings → Privacy.")
                    }
                }
            }
            .font(Theme.body)
        }
        .delaysAnswers()
        .confirmHTTPException($pending) { site in
            guard site == offer.site, valid, let list = page.httpExceptions else { return }
            saving = true
            Task {
                defer { saving = false }
                if await list.change(site, allow: true), list.allows(site), page.httpExceptions === list { visit() }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            guard let list = page.httpExceptions else { return }
            await list.prepare()
            if page.routerReview == nil, list.allows(offer.site), page.httpExceptions === list { visit() }
        }
    }

    @ViewBuilder private var choices: some View {
        Button("Cancel", role: .cancel) {
            page.httpOffer = nil
            cancel()
        }
        .keyboardShortcut(.cancelAction)
        Button("Visit once", role: .destructive) { visit() }
            .agrees()
            .accessibilityIdentifier("visitHTTPOnce")
        if let list = page.httpExceptions, !list.allows(offer.site) {
            Button("Add HTTP Exception…") { pending = offer.site }
                .disabled(list.busy)
                .agrees()
                .accessibilityIdentifier("allowHTTPInSpace")
        }
    }

    private var valid: Bool {
        !Task.isCancelled && phase == .active && !page.passive && !page.previewOnly && !page.isLoading
            && page.finishAuthentication == nil && page.externalCallback == nil
            && page.currentHTTPVisit == offer
    }

    private func visit() {
        guard valid, let target = WebAddress(offer.plain) else { return }
        page.replacePage?(PageRestoration(address: target, httpVisit: offer, engine: .webKit))
    }
}
