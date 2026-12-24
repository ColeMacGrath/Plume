import Foundation
import Observation

/// Owns one temporary browser and at most one pending local approval.
@Observable final class BrowserAssistant {
    /// The exact request and output shown to the person making the decision.
    struct Review: Identifiable {
        /// A new identity even for two identical calls.
        let id: UUID
        /// The checked action.
        let action: BrowserAction
        /// The committed site, never a page title.
        let site: String?
        /// Exactly what leaves the browser for a read.
        let output: String?
        /// Only an explicit WebKit automation approval may extend script permission.
        var offersSessionScripts = false
    }

    /// Independent, local choices that never come from tool arguments.
    struct Options {
        /// Allow visible browsing requests without repeated confirmation.
        var automatic = false
        /// Enable website scripts for eligible WebKit loads until this session ends.
        var sessionScripts = false
    }

    /// An optional page created only after the first approved visit.
    private(set) var browser: BrowserModel?
    /// The current decision, removed on completion, cancellation or expiry.
    private(set) var review: Review?
    /// The last decision for local feedback, cleared by the next request.
    private(set) var approved: Bool?
    /// True after the connection has been closed permanently.
    private(set) var stopped = false
    /// The website data of this session, replaced by an empty one after a pause.
    private(set) var storage: WebKitStorage
    private let proxy: ProxyController
    private var engine: (any PageEngine)?
    /// Automatic browsing lasts only for this connection and its initial client family.
    private(set) var automatic = false
    /// True after the owner paused automation, until a new visit is approved.
    private(set) var paused = false
    private var generation = UUID()
    private var automaticFamily: String?
    private var scriptFamily: String?
    /// Whether this connection has an explicit session-wide WebKit script grant.
    var sessionScripts: Bool { scriptFamily != nil }
    /// Routes settings proposals to the ordinary app, which requires its own confirmation.
    var propose: ((BrowserAction) async -> Bool)?
    /// Whether an ordinary Plume window must review a change.
    private(set) var waiting = false
    private var busy = false
    private var reply: CheckedContinuation<Options?, Never>?
    private var expiry: Task<Void, Never>?
    /// Only a fixed, unverified family label supplied over the pipe.
    var client: String? {
        didSet {
            if oldValue != client, oldValue != nil { stop() }
        }
    }
    private let authorized: () -> Bool
    private let lifetime: Duration
    #if !DEBUG
        private let initialPolicy = UserDefaults.standard.data(forKey: LocalStorage.proxyKey)
    #endif

    /// Creates an isolated, nonrestoring browsing context.
    /// - Parameters:
    ///   - proxy: The global routing and kill-switch policy.
    ///   - lifetime: Maximum time allowed for one approval.
    ///   - authorized: Checks that the launch still belongs to the active opt-in.
    init(proxy: ProxyController, lifetime: Duration = .seconds(60), authorized: @escaping () -> Bool) {
        self.authorized = authorized
        self.proxy = proxy
        self.lifetime = lifetime
        storage = Self.emptyStorage(proxy)
    }

    private static func emptyStorage(_ proxy: ProxyController) -> WebKitStorage {
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: nil)
        return storage
    }

    /// Completes only the named review, leaving newer decisions untouched.
    /// - Parameters:
    ///   - id: The visible review's one-use identifier.
    ///   - allow: Whether the person approved this operation.
    ///   - options: Local choices for this review, ignored on refusal.
    func answer(_ id: UUID, allow: Bool, options: Options = Options()) {
        guard review?.id == id, let reply else { return }
        self.reply = nil
        expiry?.cancel()
        expiry = nil
        review = nil
        reply.resume(returning: allow ? options : nil)
    }

    /// Revokes automation, pending replies, script grants and website data without making a network request.
    func askEveryTime() {
        generation = UUID()
        automatic = false
        automaticFamily = nil
        scriptFamily = nil
        approved = nil
        paused = !stopped
        if let review { answer(review.id, allow: false) }
        browser?.close()
        browser = nil
        engine = nil
        if !stopped { storage = Self.emptyStorage(proxy) }
    }

    /// Denies outstanding work and releases the only web view.
    func stop() {
        stopped = true
        askEveryTime()
    }

    private func ask(_ item: Review) async -> Options? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !stopped else { continuation.resume(returning: nil); return }
                reply = continuation
                review = item
                expiry = Task { [weak self, lifetime, id = item.id] in
                    do { try await Task.sleep(for: lifetime) } catch { return }
                    self?.answer(id, allow: false)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self, id = item.id] in self?.answer(id, allow: false) }
        }
    }

    private func replace(_ address: WebAddress, with kind: EngineKind, scripts: Bool = false) {
        browser?.close()
        let first = PageRestoration(address: address, engine: kind)
        let next: any PageEngine
        switch kind {
        case .webKit:
            let web = WebKitPage(storage: storage, restoration: first, assistant: true)
            if sessionScripts {
                web.assistantScriptGrant = .session
            } else if scripts {
                web.assistantScriptGrant = .site(address.authority)
            }
            next = web
        case .chromium:
            next = ChromiumPage(storage: storage, space: nil, restoration: first, assistant: true)
        }
        engine = next
        browser = BrowserModel(engine: next, restoration: first)
    }

    /// Validates the active document again after each suspension and acts only on an approved request.
    /// - Parameter action: One checked tool call.
    /// - Returns: The reviewed output or an acknowledgement, or nil on any refusal.
    func perform(_ action: BrowserAction) async -> String? {
        guard !stopped, !busy, !Task.isCancelled else { return nil }
        busy = true
        defer { busy = false }
        if let scriptFamily, scriptFamily != (action.client ?? "") {
            stop()
            return nil
        }
        if automatic, automaticFamily != action.client { stop(); return nil }
        let grant = generation
        let auto = automatic && action.tool != .scripts && !action.tool.ordinary
        let web = engine as? WebKitPage
        let chromium = engine as? ChromiumPage
        let page = browser?.navigation
        let identity = page?.searchIdentity
        let location = page?.location
        func current() -> Bool {
            guard authorized() else { stop(); return false }
            #if !DEBUG
                do {
                    let value = UserDefaults.standard.object(forKey: LocalStorage.proxyKey)
                    guard try LocalStorage.proxyEnvelope(value) == initialPolicy else { stop(); return false }
                } catch { stop(); return false }
            #endif
            guard grant == generation, !stopped, !Task.isCancelled, browser?.navigation === page,
                client == nil || client == action.client
            else { return false }
            if action.tool.ordinary { return true }
            if auto {
                guard automatic, web?.visibleAssistantWindow == true || chromium?.visibleAssistantWindow == true
                else { return false }
                if action.tool != .status && action.tool != .open,
                    web?.visibleAssistantPage != true && chromium?.visibleAssistantPage != true
                {
                    return false
                }
            }
            if action.tool == .status { return page?.searchIdentity == identity && page?.location == location }
            guard
                page?.searchIdentity == identity, page?.location == location,
                page?.panels.question == nil, page?.panels.popup == nil, page?.video.presenting != true,
                page?.awaitingSiteCommit != true, page?.isLoading != true
            else { return false }
            if action.tool == .open { return action.address != nil }
            guard let page, browser?.phase == .ready, page.secureSite != nil,
                !page.passive, !page.previewOnly, page.exitWebsite == nil, page.failure == nil,
                !page.failed, !page.showsDeviceAccess, case .web(let address, true) = page.location,
                WebAddress.assistantDestination(address.url) != nil
            else { return false }
            return (action.tool != .back || page.canGoBack) && (action.tool != .forward || page.canGoForward)
        }
        guard current() else { return nil }
        if action.tool.ordinary {
            waiting = true
            defer { waiting = false }
            guard let propose, await propose(action), current() else { return nil }
            return "Confirmed in ordinary Plume."
        }
        approved = nil
        let output: String?
        var moves = false
        switch action.tool {
        case .site: output = page?.secureSite
        case .status:
            guard let page else { return nil }
            let state =
                page.failed || page.failure != nil
                ? "failed" : page.isLoading || page.awaitingSiteCommit || browser?.phase != .ready ? "loading" : "ready"
            let scripts: String
            if web == nil {
                scripts = "unavailable (WebKit only)"
            } else if state != "ready" {
                scripts = "unknown"
            } else if page.runningScripts {
                scripts = sessionScripts ? "on (session)" : "on (site)"
            } else {
                scripts = "off"
            }
            output = "\(state) · \(page.engine.rawValue) · \(page.zoom)% · JavaScript \(scripts)"
        case .scripts:
            guard web != nil, page?.runningScripts == false else { return nil }
            output = nil
        case .engine:
            guard let page, action.detail != page.engine.rawValue.lowercased(),
                action.detail != "chromium" || ChromiumEngine.installed
            else { return nil }
            output = nil
        case .scroll:
            guard web != nil else { return nil }
            output = nil
        case .reveal:
            guard let found = await web?.reviewedExcerpt(.locate, value: action.detail), current() else { return nil }
            output =
                found == "Found"
                ? String(localized: "Match on this page.") : String(localized: "No match on this page.")
            moves = found == "Found"
        case .read, .headings, .links, .find, .inspect:
            let kind: DocumentExcerpt.Kind =
                action.tool == .inspect
                ? .outline : action.tool == .links ? .links : action.tool == .headings ? .headings : .prose
            guard let text = await web?.reviewedExcerpt(kind), current() else { return nil }
            if action.tool == .find {
                output =
                    text.localizedCaseInsensitiveContains(action.detail)
                    ? String(localized: "Match in excerpt.") : String(localized: "No match in excerpt.")
            } else {
                output = text
            }
        default: output = nil
        }
        let item = Review(
            id: UUID(), action: action, site: page?.secureSite, output: output,
            offersSessionScripts: action.tool == .open && (page == nil || web != nil))
        let decision = auto ? Options() : await ask(item)
        guard let decision, current(),
            auto || action.tool == .open || action.tool == .status || page?.canAnswerDevice == true
        else {
            approved = false; return nil
        }
        if decision.automatic, action.tool == .open {
            automaticFamily = action.client
            automatic = true
        }
        approved = true
        if moves {
            guard await web?.reviewedExcerpt(.reveal, value: action.detail) != nil, current() else { return nil }
        }
        if let output { return output }
        switch action.tool {
        case .open:
            guard let address = action.address else { return nil }
            paused = false
            if item.offersSessionScripts, decision.automatic, decision.sessionScripts {
                scriptFamily = action.client ?? ""
            }
            // A page that may run scripts never stays behind another site’s page in the history.
            var keepsPage = web != nil
            switch web?.assistantScriptGrant {
            case .site(let authority): keepsPage = authority == address.authority
            case .session: keepsPage = false
            case nil: break
            }
            if !decision.automatic, keepsPage, let browser, browser.phase == .ready, !browser.navigation.failed,
                browser.navigation.failure == nil
            {
                browser.perform(.visit(address))
            } else {
                replace(address, with: page?.engine ?? .webKit)
            }
        case .engine, .scripts:
            guard case .web(let address, true) = location, await engine?.allowsDefaultSwitch() == true, current(),
                auto || page?.canAnswerDevice == true
            else { return nil }
            replace(address, with: action.detail == "chromium" ? .chromium : .webKit, scripts: action.tool == .scripts)
        case .scroll:
            guard let result = await web?.reviewedExcerpt(.scroll, value: action.detail), current() else { return nil }
            return result
        case .back: browser?.perform(.back)
        case .forward: browser?.perform(.forward)
        case .reload: browser?.perform(.reload)
        case .larger, .smaller, .reset:
            guard let page, let change = page.changeZoom else { return nil }
            change(action.tool == .reset ? 0 : action.tool == .larger ? 1 : -1)
            return "Zoom \(page.zoom)%"
        default: return nil
        }
        return "Request accepted. Navigation may still be pending."
    }
}
