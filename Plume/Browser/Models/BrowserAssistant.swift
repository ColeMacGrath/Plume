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
    }

    /// An optional page created only after the first approved visit.
    private(set) var browser: BrowserModel?
    /// The current decision, removed on completion, cancellation or expiry.
    private(set) var review: Review?
    /// The last decision for local feedback, cleared by the next request.
    private(set) var approved: Bool?
    /// True after the connection has been closed permanently.
    private(set) var stopped = false
    private let storage = WebKitStorage()
    private var engine: WebKitPage?
    private var busy = false
    private var reply: CheckedContinuation<Bool, Never>?
    private var expiry: Task<Void, Never>?
    /// Only a fixed, unverified family label supplied through the SDK.
    var client: String?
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
        storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: nil)
        self.lifetime = lifetime
    }

    /// Completes only the named review, leaving newer decisions untouched.
    /// - Parameters:
    ///   - id: The visible review's one-use identifier.
    ///   - allow: Whether the person approved this operation.
    func answer(_ id: UUID, allow: Bool) {
        guard review?.id == id, let reply else { return }
        self.reply = nil
        expiry?.cancel()
        expiry = nil
        review = nil
        reply.resume(returning: allow)
    }

    /// Denies outstanding work and releases the only web view.
    func stop() {
        stopped = true
        if let review { answer(review.id, allow: false) }
        browser?.close()
        browser = nil
        engine = nil
    }

    private func ask(_ item: Review) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled, !stopped else { continuation.resume(returning: false); return }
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

    /// Validates the active document again after each suspension and acts only on an approved request.
    /// - Parameter action: One checked SDK call.
    /// - Returns: The reviewed output or an acknowledgement, or nil on any refusal.
    func perform(_ action: BrowserAction) async -> String? {
        guard !stopped, !busy, !Task.isCancelled else { return nil }
        busy = true
        defer { busy = false }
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
            guard !stopped, !Task.isCancelled, browser?.navigation === page,
                page?.searchIdentity == identity, page?.location == location,
                page?.panels.question == nil, page?.panels.popup == nil, page?.video.presenting != true,
                page?.awaitingSiteCommit != true, page?.isLoading != true
            else { return false }
            if action.tool == .open { return action.address != nil }
            guard let page, browser?.phase == .ready, page.secureSite != nil,
                !page.passive, !page.previewOnly, page.exitWebsite == nil, page.failure == nil,
                !page.failed, !page.showsDeviceAccess, case .web(let address, true) = page.location,
                !WebKitPage.signInAddress(address.url)
            else { return false }
            return (action.tool != .back || page.canGoBack) && (action.tool != .forward || page.canGoForward)
        }
        guard current() else { return nil }
        approved = nil
        let output: String?
        switch action.tool {
        case .site: output = page?.secureSite
        case .read, .headings, .links, .find:
            let kind: DocumentExcerpt.Kind =
                action.tool == .links ? .links : action.tool == .headings ? .headings : .prose
            guard let text = await engine?.reviewedExcerpt(kind), current() else { return nil }
            if action.tool == .find {
                output =
                    text.localizedCaseInsensitiveContains(action.detail)
                    ? String(localized: "Match in excerpt.") : String(localized: "No match in excerpt.")
            } else {
                output = text
            }
        default: output = nil
        }
        let item = Review(id: UUID(), action: action, site: page?.secureSite, output: output)
        guard await ask(item), current(), action.tool == .open || page?.canAnswerDevice == true else {
            approved = false; return nil
        }
        approved = true
        if let output { return output }
        switch action.tool {
        case .open:
            guard let address = action.address else { return nil }
            if let browser, browser.phase == .ready, !browser.navigation.failed, browser.navigation.failure == nil {
                browser.perform(.visit(address))
            } else {
                browser?.close()
                let first = PageRestoration(address: address)
                let engine = WebKitPage(storage: storage, restoration: first, assistant: true)
                self.engine = engine
                browser = BrowserModel(engine: engine, restoration: first)
            }
        case .back: browser?.perform(.back)
        case .forward: browser?.perform(.forward)
        case .reload: browser?.perform(.reload)
        case .larger: page?.changeZoom?(1)
        case .smaller: page?.changeZoom?(-1)
        case .reset: page?.changeZoom?(0)
        default: return nil
        }
        return "Request accepted. Navigation may still be pending."
    }
}
