import Foundation
import Observation

/// Stores device choices in memory for one space until quit.
@Observable final class SitePanelModel: DeviceDelegate {
    private let clock: () -> ContinuousClock.Instant

    /// Creates a permission session without loading site data.
    ///
    /// - Parameter clock: The monotonic source for limiting repeated questions.
    init(clock: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.clock = clock
    }

    private let pages = NSHashTable<PageNavigation>.weakObjects()
    /// Whether the quit warning covers the space's browser controls.
    ///
    /// Cancel unanswered prompts and stop capture before hiding the indicators.
    var showingQuitWarning = false {
        didSet {
            guard showingQuitWarning, !oldValue else { return }
            for page in pages.allObjects where page.devices === self {
                cancel(page)
                page.dismissPanels()
                page.revoke()
            }
        }
    }
    private var choices: [DeviceRequest: Bool] = [:]
    /// Answered devices in decision order, grouped by top-level site.
    private(set) var history: [String: [DeviceRequest]] = [:]

    /// Looks up the answer for an individual device.
    ///
    /// - Parameter request: The device and exact pair of sites.
    /// - Returns: True for a grant, false for a denial or nil for no choice.
    func decision(for request: DeviceRequest) -> Bool? {
        choices[request]
    }

    private weak var presenting: PageNavigation?
    private var response: ((Bool) -> Void)?
    private var lastPrompt: [String: ContinuousClock.Instant] = [:]

    /// A question visible only in the originating tab.
    private(set) var question: DeviceRequest?

    /// Connects the currently displayed tab.
    ///
    /// - Parameter page: The visible tab's navigation state.
    func attach(_ page: PageNavigation) {
        pages.add(page)
        page.devices = self
    }

    /// Ends a tab's pending question and stops device access when hidden.
    ///
    /// - Parameter page: The departing tab.
    func detach(_ page: PageNavigation) {
        cancel(page)
        page.devices = nil
        page.revoke()
    }

    /// Finds the question belonging to the visible tab.
    ///
    /// - Parameter page: The tab to check.
    /// - Returns: Its question, or nil when idle or presented elsewhere.
    func prompt(for page: PageNavigation) -> DeviceRequest? {
        guard let question, presenting === page else { return nil }
        return question
    }

    func request(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void) {
        guard !showingQuitWarning, page.devices === self, page.secureSite == request.site, page.canAnswer(),
            question == nil
        else {
            reply(false)
            return
        }
        let capabilities = request.capabilities
        let saved = capabilities.compactMap { choices[$0] }
        if saved.contains(false) || saved.count == capabilities.count {
            reply(!saved.contains(false))
            return
        }
        let now = clock()
        guard lastPrompt[request.site].map({ now - $0 >= .seconds(5) }) ?? true else {
            reply(false)
            return
        }
        lastPrompt[request.site] = now
        presenting = page
        response = reply
        question = request
    }

    /// Applies a choice only to the page and question still on screen.
    ///
    /// - Parameters:
    ///   - request: The question the person saw.
    ///   - page: Its originating tab.
    ///   - allow: Whether to grant access until quit or revocation.
    func answer(_ request: DeviceRequest, on page: PageNavigation, allow: Bool) {
        guard presenting === page, question == request else { return }
        guard !showingQuitWarning, page.devices === self, page.secureSite == request.site, page.canAnswer() else {
            cancel(page)
            return
        }
        for capability in request.capabilities where choices[capability] == nil {
            choices[capability] = allow
            history[request.site, default: []].append(capability)
        }
        finish(allow)
    }

    func cancel(_ page: PageNavigation) {
        if presenting === page { finish(false) }
    }

    private func finish(_ allowed: Bool) {
        let reply = response
        response = nil
        presenting = nil
        question = nil
        reply?(allowed)
    }

    /// Checks whether this top-level site has saved decisions.
    ///
    /// - Parameter site: The site's normalized HTTPS authority.
    /// - Returns: Whether a reset would remove saved answers.
    func hasChoices(for site: String) -> Bool {
        history[site] != nil
    }

    /// Forgets this site's answers across all its frames and stops ongoing capture.
    ///
    /// - Parameter site: The top-level site in this space.
    func reset(_ site: String) {
        for key in history.removeValue(forKey: site) ?? [] { choices[key] = nil }
        if question?.site == site { finish(false) }
        for page in pages.allObjects where page.secureSite == site {
            page.revoke()
        }
    }
}

#if DEBUG
    extension SitePanelModel {
        /// Starts the simulated permission question after the fixture is attached.
        ///
        /// - Parameter page: The selected simulated page.
        func simulatePermission(on page: PageNavigation) {
            guard CommandLine.arguments.contains("-uitest-permission") else { return }
            let active = CommandLine.arguments.contains("-uitest-reduced-permission")
            page.camera = active
            page.canAnswer = { true }
            page.stopCapture = { [weak page] in
                page?.camera = false
                page?.microphone = false
            }
            guard
                let example = DeviceRequest(
                    location: page.location, origin: "birds.example",
                    frame: "calls.example", embedded: true, resource: active ? .microphone : .both)
            else { return }
            request(example, on: page) { [weak page] allowed in
                if !active { page?.camera = allowed }
                page?.microphone = allowed
            }

        }
    }
#endif
