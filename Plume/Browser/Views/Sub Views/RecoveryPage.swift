import SwiftUI

/// A browser-owned explanation that never displays a server's diagnostic text.
struct RecoveryPage: View {
    /// The failure that prevented the page from loading.
    let reason: PageFailure
    /// A safe retry, absent for certificate failures and nonrepeatable requests.
    var retry: (() -> Void)?
    /// Restores the original page after a failed provisional request.
    var back: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.indent) {
                Image(systemName: reason.symbol)
                    .font(Theme.recoverySymbol)
                    .accessibilityHidden(true)
                    .frame(width: Theme.emblem, height: Theme.emblem)
                    .background(.quaternary, in: Circle())
                Text(reason.title)
                    .font(Theme.heading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("recoveryHeading")
                Text(reason.detail)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: Theme.line)
                HStack {
                    if let back {
                        Button("Return to previous page", action: back)
                            .keyboardShortcut(.cancelAction)
                    }
                    if let retry, reason != .certificate {
                        Button("Try again", action: retry)
                            .keyboardShortcut(.defaultAction)
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .multilineTextAlignment(.center)
            .padding(Theme.outer)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical) { length, _ in max(Theme.recovery, length * 0.9) }
        }
        .background(Theme.canvas)
    }
}

extension PageFailure {
    /// The system image accompanying the explanation.
    fileprivate var symbol: String {
        switch self {
        case .offline: "wifi.slash"
        case .unreachable: "network.slash"
        case .certificate: "lock.trianglebadge.exclamationmark"
        case .terminated: "arrow.clockwise.circle"
        case .locationEnded: "location.slash"
        case .unavailable: "doc.questionmark"
        }
    }

    /// The short heading read by VoiceOver.
    fileprivate var title: LocalizedStringResource {
        switch self {
        case .offline: "You’re offline."
        case .unreachable: "This site couldn’t be reached."
        case .certificate: "The connection isn’t secure."
        case .terminated: "This page stopped responding."
        case .locationEnded: "Location access ended."
        case .unavailable: "This page couldn’t open."
        }
    }

    /// A recovery suggestion independent of website content.
    fileprivate var detail: LocalizedStringResource {
        switch self {
        case .offline: "Check your internet connection, then try again."
        case .unreachable: "Try again later or open a new tab."
        case .certificate: "Plume couldn’t verify this connection. Open a new tab to visit another site."
        case .terminated: "Your other tabs are still open. Reload this page when you’re ready."
        case .locationEnded: "Plume closed this page to stop sharing your location. Reopen it when you’re ready."
        case .unavailable: "Try again in a moment or open a new tab."
        }
    }
}

#if DEBUG
    #Preview("Offline") { RecoveryPage(reason: .offline, retry: {}) }
    #Preview("Certificate") { RecoveryPage(reason: .certificate, back: {}) }
    #Preview("Small") { RecoveryPage(reason: .terminated, retry: {}).frame(width: 480, height: 220) }
#endif
