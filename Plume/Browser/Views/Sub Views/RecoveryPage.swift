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
    /// Whether a public site asked for over HTTP didn’t answer over HTTPS.
    var missingHTTPS = false
    /// The start page of a website that has no page at the requested address.
    var home: WebAddress?
    /// Opens the website’s start page in this tab.
    var openHome: ((WebAddress) -> Void)?
    /// Opens Google’s advice in this space, where its rules and the kill switch apply.
    var openLink: ((WebAddress) -> Void)?
    /// What is known about a page whose process ended.
    var stop: PageStop?
    /// Opens the stopped page again, absent once that already failed or its address can’t be requested again.
    var reopen: ((StopChoice) -> Void)?
    /// Whether the stopped page used Chromium, so WebKit is another way to open it.
    var usedChromium = false
    /// Closes this tab.
    var closeTab: (() -> Void)?
    /// Opens the feather game, offered only where a page is missing or out of reach.
    var play: (() -> Void)?
    @Environment(\.plumeTheme) private var theme
    @FocusState private var returning: Bool

    private var explanation: LocalizedStringResource {
        if reason == .notFound, let home {
            // The name comes from the address that answered over HTTPS, never from the website’s text.
            return "\(home.authority) answered, but it has no page at this address."
        }
        if reason == .unreachable, missingHTTPS {
            return "This site didn’t answer over HTTPS. Plume opens public sites only over a secure connection."
        }
        if reason == .certificate { return connection?.detail ?? reason.detail }
        if reason == .terminated, stop?.isRepeated == true {
            return "It stopped again. Close this tab, or continue in a new one."
        }
        if reason == .terminated, reopen != nil, stop?.harden != nil {
            return "You can close this tab or try opening the page with extra protection."
        }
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
        ScenePage(scene: reason.scene, title: reason.title) {
            Text(explanation)
                .font(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
            #if !PLUME_STORE
                if offersWebKit {
                    Text("WebKit requests this page again. Sign-ins and form edits stay with Chromium.")
                        .font(.callout)
                        .foregroundStyle(theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            if let play, reason.allowsPlay {
                Button(action: play) {
                    Label("Play a game", systemImage: "gamecontroller")
                        .font(.callout)
                        .foregroundStyle(theme.muted)
                        .padding(Theme.inset)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("recoveryPlay")
            }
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

    /// Whether trying again is the wrong thing to suggest first.
    private var prefersLeaving: Bool {
        #if !PLUME_STORE
            if reason == .suspectedThreat { return true }
        #endif
        return reason == .certificate || reason == .notFound || retry == nil
    }

    #if !PLUME_STORE
        private var offersWebKit: Bool { reason == .terminated && usedChromium && reopen != nil }
    #endif

    @ViewBuilder private func actions() -> some View {
        if reason == .terminated, back == nil, closeTab != nil || reopen != nil {
            stoppedActions()
        } else {
            usualActions()
        }
    }

    /// Leaving comes first, and the one that has Plume’s color is the way to go on.
    @ViewBuilder private func stoppedActions() -> some View {
        if let closeTab {
            Button("Close tab", action: closeTab)
                .buttonStyle(.glass)
                .accessibilityIdentifier("recoveryCloseTab")
        }
        #if !PLUME_STORE
            if offersWebKit, let reopen {
                Button("Open in WebKit") { reopen(.webKit) }
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("recoveryWebKit")
            }
        #endif
        if let reopen {
            let hardens = stop?.harden != nil
            Button(hardens ? "Retry with hardened browsing" : "Retry") { reopen(hardens ? .harden : .retry) }
                .keyboardShortcut(.defaultAction)
                .prominent()
                .rehearses()
                .accessibilityIdentifier("recoveryRetry")
        } else if stop?.isRepeated != true, let retry {
            Button("Retry", action: retry)
                .keyboardShortcut(.defaultAction)
                .prominent()
                .rehearses()
                .accessibilityIdentifier("recoveryRetry")
        } else if let newTab {
            Button("Open new tab", action: newTab)
                .keyboardShortcut(.defaultAction)
                .prominent()
                .rehearses()
                .accessibilityIdentifier("recoveryNewTab")
        }
    }

    @ViewBuilder private func usualActions() -> some View {
        if let back {
            BackButton(title: reason == .notFound ? "Go back" : "Return to previous page", isMain: prefersLeaving, back)
                .focused($returning)
        } else if prefersLeaving, let newTab {
            Button("Open new tab", action: newTab)
                .prominent()
                .rehearses()
                .accessibilityIdentifier("recoveryNewTab")
        }
        if reason == .notFound {
            if let home, let openHome {
                Button("Open \(home.authority)") { openHome(home) }
                    // The end of a long name says whose website it is.
                    .lineLimit(1)
                    .truncationMode(.head)
                    .buttonStyle(.glass)
            }
        } else if let retry, reason != .certificate {
            if prefersLeaving {
                Button("Try again", action: retry).buttonStyle(.glass)
            } else {
                Button("Try again", action: retry)
                    .keyboardShortcut(.defaultAction)
                    .prominent()
                    .rehearses()
            }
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
    /// Whether the page may offer a game.
    ///
    /// Nothing may draw attention away from a warning or from a decision about safety.
    fileprivate var allowsPlay: Bool {
        switch self {
        case .offline, .unreachable, .notFound: true
        default: false
        }
    }

    /// The drawing above the explanation.
    fileprivate var scene: VaneScene {
        switch self {
        case .offline: .offline
        case .unreachable: .unreachable
        case .certificate: .certificate
        case .callEnded: .capture
        case .terminated: .terminated
        case .proxyBlocked: .proxy
        #if !PLUME_STORE
            case .suspectedThreat: .threat
        #endif
        case .notFound: .notFound
        case .unavailable: .unavailable
        }
    }

    /// The short heading read by VoiceOver.
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .offline: "Not a breath of wind."
        case .unreachable: "Returned to sender."
        case .certificate: "The connection isn’t secure."
        case .callEnded: "Capture stopped."
        case .terminated: "This page stopped unexpectedly."
        #if !PLUME_STORE
            case .proxyBlocked: "Blocked by Proxy Kill Switch."
        #else
            case .proxyBlocked: "Waiting for your decision."
        #endif
        #if !PLUME_STORE
            case .suspectedThreat: "This site may be dangerous."
        #endif
        case .notFound: "No page by that name."
        case .unavailable: "Well, that’s a blot."
        }
    }

    /// A recovery suggestion independent of website content.
    fileprivate var detail: LocalizedStringResource {
        switch self {
        case .offline: "You’re offline. Check your internet connection, then try again."
        case .unreachable: "This site couldn’t be reached. Try again later or open a new tab."
        case .certificate: "Plume couldn’t verify this connection. Open a new tab to visit another site."
        case .callEnded: "Plume closed this page to stop all capture. Reopen it when you’re ready."
        case .terminated: "You can close this tab or try opening the page again."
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
        case .notFound: "The website answered, but it has no page at this address."
        case .unavailable: "This page couldn’t open. Try again in a moment or open a new tab."
        }
    }
}

#if DEBUG
    #Preview("Offline") { RecoveryPage(reason: .offline, retry: {}, play: {}) }
    #Preview("Certificate") { RecoveryPage(reason: .certificate, back: {}) }
    #Preview("Not found") { RecoveryPage(reason: .notFound, back: {}) }
    #Preview("Stopped") {
        RecoveryPage(reason: .terminated, stop: PageStop(harden: { true }), reopen: { _ in }, closeTab: {})
    }
    #Preview("Stopped again") {
        RecoveryPage(reason: .terminated, newTab: {}, stop: PageStop(isRepeated: true), closeTab: {})
    }
    #Preview("Small") { RecoveryPage(reason: .terminated, retry: {}).frame(width: 480, height: 220) }
#endif
