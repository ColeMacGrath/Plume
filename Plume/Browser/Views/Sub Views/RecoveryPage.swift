import SwiftUI

/// A browser-owned explanation that never displays a server's diagnostic text.
struct RecoveryPage: View {
    /// The failure that prevented the page from loading.
    let reason: PageFailure
    /// A safe retry, absent for certificate failures and nonrepeatable requests.
    var retry: (() -> Void)?
    /// Restores the original page after a failed provisional request.
    var back: (() -> Void)?

    /// Opens a blank tab without sending another request.
    var newTab: (() -> Void)?
    /// Opens Proxy & Kill Switch settings when a proxy failure blocks loading.
    var openProxySettings: (() -> Void)?
    /// Why the requested route failed, without exposing the destination.
    var proxy: ProxyDecision = .direct
    /// Whether endpoint preflight succeeded before the load failed.
    var portAnswered = false
    /// The last committed document, distinct from a failed destination.
    var previous: PageLocation = .empty
    /// The failed TLS operation if supplied by the system.
    var connection: ConnectionFailure?
    /// Opens a separate local HTTP warning without retrying or trusting the failed HTTPS connection.
    var reviewHTTP: (() -> Void)?
    /// Opens Google’s advice in this space, where its rules and the kill switch apply.
    var openLink: ((WebAddress) -> Void)?
    @Environment(\.plumeTheme) private var theme
    @FocusState private var returning: Bool

    private var explanation: LocalizedStringResource {
        if reason == .certificate { return connection?.detail ?? reason.detail }
        guard reason == .proxyBlocked else { return reason.detail }
        #if !PLUME_STORE
            if proxy == .blocked(.routeChanged) { return "Routing changed. Reload to use the new protection." }
            if proxy == .blocked(.manualKillSwitch) {
                return "The manual kill switch is on. Turn it off in Proxy settings before trying again."
            }
            if portAnswered {
                return
                    "The proxy port answered, but the page couldn’t load through it. Check the protocol and sign-in details."
            }
            if case .blocked(.proxyUnreachable) = proxy {
                return "The required proxy isn’t responding. Plume will check again while this tab is active."
            }
        #endif
        return reason.detail
    }

    var body: some View {
        RecoveryLayout(title: reason.title, symbol: reason.symbol) {
            Text(explanation)
                .font(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
            #if !PLUME_STORE
                if reason == .suspectedThreat, openLink != nil {
                    if let advisory = URL(string: "https://developers.google.com/safe-browsing/v4/advisory"),
                        let threats = URL(
                            string: "https://developers.google.com/search/docs/monitor-debug/security/malware")
                    {
                        Link("Advisory provided by Google", destination: advisory)
                        Link("Learn about unsafe sites", destination: threats)
                    }
                }
            #endif
            if back != nil, case .web = previous {
                SiteIdentity(location: previous)
                    .padding(Theme.gap)
                    .background(theme.field, in: Capsule())
                    .frame(maxWidth: Theme.line)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.space) { actions() }.fixedSize()
                VStack(spacing: Theme.space) { actions() }
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        }
        .defaultFocus($returning, back != nil)
        // The system would hand the address to the default browser, outside this space.
        .environment(
            \.openURL,
            OpenURLAction { url in
                if let address = WebAddress(url) { openLink?(address) }
                return .handled
            })
    }

    @ViewBuilder private func actions() -> some View {
        if let back {
            Button("Return to previous page", action: back)
                .keyboardShortcut(.cancelAction)
                .focused($returning)
                .buttonStyle(.glass)
        }
        if let retry, reason != .certificate {
            Button("Try again", action: retry)
                .keyboardShortcut(.defaultAction)
                .prominent()
        } else if back == nil, let newTab {
            Button("Open new tab", action: newTab)
                .buttonStyle(.glass)
                .accessibilityIdentifier("recoveryNewTab")
        }
        if let reviewHTTP {
            Button("Review HTTP visit…", action: reviewHTTP)
                .buttonStyle(.glass)
                .accessibilityIdentifier("reviewRouterHTTP")
        }
        #if !PLUME_STORE
            if reason == .proxyBlocked, let openProxySettings {
                Button("Proxy settings", action: openProxySettings)
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("recoveryProxySettings")
            }
        #endif
    }
}

private extension ConnectionFailure {
    var detail: LocalizedStringResource {
        switch self {
        case .date: "The certificate date is invalid. Check the date and time on your Mac."
        case .future: "This certificate is not valid yet. Check the date and time on your Mac."
        case .issuer: "Your Mac doesn’t recognize this certificate issuer."
        case .untrusted: "Your Mac couldn’t verify the identity of this site."
        case .client: "This site requires a valid client certificate."
        case .transport: "Plume couldn’t establish an encrypted connection."
        }
    }
}

extension PageFailure {
    /// The system image accompanying the explanation.
    fileprivate var symbol: String {
        switch self {
        case .offline: "wifi.slash"
        case .unreachable: "network.slash"
        case .certificate: "lock.trianglebadge.exclamationmark"
        case .callEnded: "hand.raised.fill"
        case .terminated: "arrow.clockwise.circle"
        case .proxyBlocked: "shield.slash"
        #if !PLUME_STORE
            case .suspectedThreat: "exclamationmark.shield"
        #endif
        case .unavailable: "doc.questionmark"
        }
    }

    /// The short heading read by VoiceOver.
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .offline: "You’re offline."
        case .unreachable: "This site couldn’t be reached."
        case .certificate: "The connection isn’t secure."
        case .callEnded: "Capture stopped."
        case .terminated: "This page stopped responding."
        #if !PLUME_STORE
            case .proxyBlocked: "Blocked by Proxy Kill Switch."
        #else
            case .proxyBlocked: "Waiting for your decision."
        #endif
        #if !PLUME_STORE
            case .suspectedThreat: "This site may be dangerous."
        #endif
        case .unavailable: "This page couldn’t open."
        }
    }

    /// A recovery suggestion independent of website content.
    fileprivate var detail: LocalizedStringResource {
        switch self {
        case .offline: "Check your internet connection, then try again."
        case .unreachable: "Try again later or open a new tab."
        case .certificate: "Plume couldn’t verify this connection. Open a new tab to visit another site."
        case .callEnded: "Plume closed this page to stop all capture. Reopen it when you’re ready."
        case .terminated: "Your other tabs are still open. Reload this page when you’re ready."
        #if !PLUME_STORE
            case .proxyBlocked:
                "Plume blocked this request under your proxy rules. Check the proxy settings and try again."
        #else
            case .proxyBlocked: "Pages open after you decide about your saved proxy rules."
        #endif
        #if !PLUME_STORE
            case .suspectedThreat:
                "Plume stopped this page because it may contain malware or try to steal information. Google may miss threats or flag safe sites by mistake."
        #endif
        case .unavailable: "Try again in a moment or open a new tab."
        }
    }
}

#if DEBUG
    #Preview("Offline") { RecoveryPage(reason: .offline, retry: {}) }
    #Preview("Certificate") { RecoveryPage(reason: .certificate, back: {}) }
    #Preview("Small") { RecoveryPage(reason: .terminated, retry: {}).frame(width: 480, height: 220) }
#endif
