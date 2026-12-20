import SwiftUI

/// A transport decision shown only when the exact requested HTTP destination failed to upgrade.
struct HTTPWarning: View {
    /// The selected document that initiated the secure request.
    let page: PageNavigation
    /// Returns to the previous page or cancels the remaining offer.
    let cancel: () -> Void
    /// The pair of checked destinations attached to that request.
    let offer: HTTPDestination
    @Environment(\.plumeTheme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var saving = false

    var body: some View {
        RecoveryLayout(
            title: "This connection would be public", symbol: "lock.open.trianglebadge.exclamationmark"
        ) {
            VStack(spacing: Theme.indent) {
                Text(verbatim: QuestionHeading.wrapped(offer.site))
                    .font(Theme.body.bold().monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Theme.space)
                    .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.gap))
                    .accessibilityLabel(Text(verbatim: offer.site))
                    .accessibilityIdentifier("httpDestination")
                Text(
                    "HTTPS didn’t connect. Anyone on the network could read or change this page. Don’t enter passwords or personal information."
                )
                Text("Plume opens it without your cookies or JavaScript. Redirects stay blocked.")
                    .font(.callout)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.space) { choices }.fixedSize()
                    VStack(spacing: Theme.space) { choices }
                }
                .disabled(saving)
                .controlSize(.large)
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                if !offer.isPrivateNetwork, let list = page.httpExceptions {
                    if list.failed {
                        Text("Couldn’t update HTTP exceptions. Check site controls before trying again.")
                    } else {
                        Text("Remove exceptions in Site information on any secure page in this space.")
                    }
                }
            }
            .font(Theme.body)
        }
        .task(id: offer.plain) {
            guard !offer.isPrivateNetwork, let list = page.httpExceptions else { return }
            await list.prepare()
            if list.allows(offer.site) { visit() }
        }
    }

    @ViewBuilder private var choices: some View {
        Button("Cancel", role: .cancel) {
            page.httpOffer = nil
            cancel()
        }
        .keyboardShortcut(.cancelAction)
        Button("Visit once", role: .destructive) { visit() }
            .accessibilityIdentifier("visitHTTPOnce")
        if !offer.isPrivateNetwork, let list = page.httpExceptions {
            Button("Allow in this space", role: .destructive) {
                saving = true
                Task {
                    defer { saving = false }
                    if await list.change(offer.site, allow: true), list.allows(offer.site) { visit() }
                }
            }
            .disabled(list.busy)
            .accessibilityIdentifier("allowHTTPInSpace")
        }
    }

    private func visit() {
        guard !Task.isCancelled, phase == .active, !page.passive, page.httpOffer == offer,
            page.failure == .unreachable, let target = WebAddress(offer.plain)
        else { return }
        page.replacePage?(PageRestoration(address: target, httpVisit: offer))
    }
}
