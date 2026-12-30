import Foundation
import Observation

#if os(macOS)
    /// What a server could learn the person's identity from.
    struct WorkRequest: Equatable {
        /// The names of the matching certificates, or none for the Mac's work account.
        let certificates: [String]
        /// Whether the answer can be kept, which a private window never does.
        let remembers: Bool
    }
#endif

/// A native decision associated with a single document.
struct PageQuestion: Equatable, Identifiable {
    /// The reason for showing the panel.
    enum Kind: Equatable {
        /// A notice with one dismissal button.
        case alert
        /// An affirmative or negative answer.
        case confirm
        /// A question with a suggested answer.
        case prompt(String)
        /// A possible unsent edit before navigation.
        case leave
        /// A checked app authorization return that requires explicit consent.
        case externalApp
        /// A sign-in answer for an app that waits on a port of this Mac.
        case localApp
        /// A save decision for a file that the site started by itself, which the person can keep for this site.
        case generatedDownload(remembers: Bool)
        /// A website link that asks to open the named app through its custom URL scheme.
        case appLink(String)
        /// A server that needs a name and password before it sends the page.
        case signIn(retry: Bool)
        #if os(macOS)
            /// A native card where macOS can insert a login for the page's own fields.
            case fill(name: Bool, password: Bool)
            /// A passkey to create or use.
            case passkey(PasskeyPrompt)
            /// The Mac's work account or a certificate that a server asks for.
            case work(WorkRequest)
        #endif
    }

    /// The answer that agrees and also keeps the choice for this site.
    static let always = "always"

    /// The unique presentation, even for identical messages.
    let id = UUID()
    /// The committed site that owns the page.
    let site: String
    /// The requested controls.
    let kind: Kind
    /// Bounded plain text supplied by the site.
    let message: String

    /// Splits a sign-in answer into its two parts.
    ///
    /// HTTP joins them with a colon, so a name can't contain one. Both parts are bounded.
    ///
    /// - Parameter answer: The answer from the native question.
    /// - Returns: The name and password, or nil after a refusal.
    static func login(_ answer: String?) -> (user: String, password: String)? {
        guard let answer, let split = answer.firstIndex(of: ":"), split != answer.startIndex else { return nil }
        let user = String(answer[..<split])
        let password = String(answer[answer.index(after: split)...])
        guard user.utf8.count <= 256, password.utf8.count <= 256 else { return nil }
        return (user, password)
    }

    #if os(macOS)
        /// Splits the answer from a login card.
        ///
        /// Neither field can hold a line break.
        ///
        /// - Parameter answer: The answer from the native question.
        /// - Returns: The name and password, or nil after a refusal or for text that is too long.
        static func filled(_ answer: String?) -> (name: String, password: String)? {
            guard let answer, let split = answer.firstIndex(of: "\n") else { return nil }
            let name = String(answer[..<split])
            let password = String(answer[answer.index(after: split)...])
            guard !(name.isEmpty && password.isEmpty), !password.contains("\n"),
                name.utf8.count <= LoginFile.longest, password.utf8.count <= LoginFile.longest
            else { return nil }
            return (name, password)
        }

        /// Reads the answer about a work account or a certificate.
        ///
        /// - Parameters:
        ///   - answer: The answer from the native question.
        ///   - count: How many certificates it listed, or zero for the work account.
        /// - Returns: The chosen position and whether to keep the choice, or nil after a refusal.
        static func work(_ answer: String?, of count: Int) -> (index: Int, always: Bool)? {
            guard let parts = answer?.split(separator: ":"), parts.count == 2, let index = Int(parts[1]),
                (0..<max(1, count)).contains(index), parts[0] == "once" || parts[0] == "always"
            else { return nil }
            return (index, parts[0] == "always")
        }
    #endif

    /// Limits work even for long combining sequences and removes layout controls.
    ///
    /// - Parameter text: Untrusted website text.
    /// - Returns: At most 512 Unicode scalars on one logical line.
    nonisolated static func clean(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars.prefix(512) {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: result.append(" ")
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

/// One blocked destination, held until the user acts in the browser controls.
struct Popup: Equatable, Identifiable {
    /// The request identity protects against stale clicks.
    let id = UUID()
    /// The initiating authority.
    let site: String
    /// The checked address to open in a fresh child tab.
    let destination: WebAddress
}

/// A request to open an app that arrived during the pause after an earlier answer.
struct HeldApp: Equatable, Identifiable {
    /// The request identity protects against stale clicks.
    let id = UUID()
    /// The verified requesting site.
    let site: String
    /// The signed app's display name.
    let app: String
}

/// One pending answer per page with no queue for repeated requests.
@Observable final class PagePanels {
    /// Gives this panel exclusive use of Escape after accepting a request.
    @ObservationIgnored var didPresent: (() -> Void)?
    /// The question currently visible in the browser.
    private(set) var question: PageQuestion?
    /// A destination awaiting an explicit user action.
    private(set) var popup: Popup?
    /// The site allowed to offer links in this tab.
    private(set) var permittedSite: String?
    /// An app request held back instead of interrupting right after an answer.
    private(set) var heldApp: HeldApp?
    @ObservationIgnored private var resumeHeld: (() -> Void)?

    /// Whether a request that wasn't caused by a fresh click must wait.
    var pausing: Bool { ContinuousClock.now < nextMessage }
    private var reply: ((String?) -> Void)?
    private var nextMessage = ContinuousClock.now
    private var nextPopup = ContinuousClock.now

    /// Presents a message or immediately declines competing and repeated messages.
    ///
    /// - Parameters:
    ///   - site: The verified source.
    ///   - kind: The requested interaction.
    ///   - message: Plain page text.
    ///   - clicked: Whether the person's own click caused the request. A click skips the short
    ///     pause after the previous answer, which only exists to stop pages from repeating questions.
    ///   - answer: Receives nil on cancellation, otherwise the user's answer.
    func ask(
        site: String, kind: PageQuestion.Kind, message: String, clicked: Bool = false,
        answer: @escaping (String?) -> Void
    ) {
        guard question == nil, kind == .leave || clicked || ContinuousClock.now >= nextMessage else {
            answer(nil)
            return
        }
        reply = answer
        question = PageQuestion(site: site, kind: kind, message: PageQuestion.clean(message))
        didPresent?()
    }

    /// Resolves only the presentation the user saw.
    ///
    /// - Parameters:
    ///   - item: The original question.
    ///   - value: A response or nil for cancellation.
    func finish(_ item: PageQuestion, value: String?) {
        guard item.id == question?.id else { return }
        let callback = reply
        reply = nil
        question = nil
        if item.kind != .leave { nextMessage = .now + .seconds(5) }
        callback?(value)
    }

    /// Offers one HTTPS destination without navigating or replacing an unanswered offer.
    ///
    /// - Parameters:
    ///   - site: The verified initiating site.
    ///   - url: The requested destination.
    func offer(from site: String, url: URL?) {
        guard popup == nil, ContinuousClock.now >= nextPopup,
            let url, url.scheme?.lowercased() == "https", let address = WebAddress(url)
        else { return }
        popup = Popup(site: site, destination: address)
        didPresent?()
    }

    /// Changes whether this site may offer a direct Open button in this tab.
    ///
    /// - Parameter site: The site to allow, or nil to block it.
    func permit(_ site: String?) {
        permittedSite = site
    }

    /// Consumes one native click for the exact offer still on screen.
    ///
    /// - Parameters:
    ///   - item: The rendered request.
    ///   - page: The original page with its current trust evidence.
    /// - Returns: A destination only for an allowed and still active site.
    func take(_ item: Popup, on page: PageNavigation) -> WebAddress? {
        guard popup?.id == item.id, page.panels === self, permittedSite == item.site,
            page.secureSite == item.site, page.canAnswer(), question == nil
        else { return nil }
        dismissPopup()
        return item.destination
    }

    /// Clears the offer and briefly suppresses repeated requests.
    func dismissPopup() {
        popup = nil
        nextPopup = .now + .seconds(2)
    }

    /// Shows a quiet notice for an app request that arrived during the pause, replacing an older one.
    ///
    /// - Parameters:
    ///   - site: The verified requesting site.
    ///   - app: The signed handler's name.
    ///   - resume: Asks the full question again after the person chooses Review.
    func hold(site: String, app: String, resume: @escaping () -> Void) {
        guard question == nil else { return }
        heldApp = HeldApp(site: site, app: app)
        resumeHeld = resume
        didPresent?()
    }

    /// Reopens the question for the exact notice still on screen.
    ///
    /// - Parameter item: The rendered notice.
    func review(_ item: HeldApp) {
        guard heldApp?.id == item.id, question == nil else { return }
        let resume = resumeHeld
        dismissHeld()
        resume?()
    }

    /// Clears the held notice without opening anything.
    func dismissHeld() {
        heldApp = nil
        resumeHeld = nil
    }

    /// Cancels pending answers when the document or selection changes.
    func cancel() {
        popup = nil
        dismissHeld()
        if let question { finish(question, value: nil) }
    }
}
