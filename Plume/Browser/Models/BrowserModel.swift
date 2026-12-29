import Observation
import SwiftUI

/// Owns the lifetime and visibility of the page in one tab.
@Observable final class BrowserModel {
    /// What the page area should display.
    enum Phase {
        /// The window background while WebKit prepares the first document.
        case loading
        /// A verified committed document or a completed load.
        case ready
        /// A native message if the document could not be shown.
        case failed
    }

    /// Unsubmitted input kept in memory while the address bar is temporarily hidden.
    var draft = ""
    /// A pending native output request, true for a file and false for the print panel.
    var output: Bool?
    /// Whether the document changed or printing could not be completed.
    var outputFailed = false
    #if os(macOS)
        /// A transient search, isolated from the address field and command bar.
        let finder = FindModel()
    #endif

    /// The current presentation of the page.
    private(set) var phase = Phase.loading
    /// The last picture of this tab during wake, removed at presentation or timeout.
    var picture: PlatformImage? {
        guard let snapshot else { return nil }
        switch navigation.location {
        case .empty: return snapshot
        case .local: return source == nil ? snapshot : nil
        case .web(let address, _): return source == address ? snapshot : nil
        }
    }
    private var snapshot: PlatformImage?
    private var source: WebAddress?

    /// The initial destination while awaiting the first document, without any trust claim.
    var openingAddress: WebAddress? {
        guard phase == .loading, navigation.location == .empty, navigation.failure == nil else { return nil }
        return source
    }

    /// The host and port of ``openingAddress`` until someone starts typing.
    var openingAuthority: String? { draft.isEmpty ? openingAddress?.authority : nil }

    private let engine: any PageEngine
    @ObservationIgnored private weak var borrowedView: PlatformView?
    #if !PLUME_STORE
        @ObservationIgnored private var reloadCheck: Task<Void, Never>?
    #endif

    /// Creates an unopened page area.
    ///
    /// - Parameters:
    ///   - engine: The page owned by this tab.
    ///   - restoration: The destination and picture captured before sleeping.
    init(engine: any PageEngine, restoration: PageRestoration? = nil) {
        snapshot = restoration?.picture
        source = restoration?.address
        self.engine = engine
        #if os(macOS)
            navigation.pull.reload = { [weak self] in self?.perform(.reload) }
        #endif
        if restoration?.httpVisit == nil, let offer = source?.upgrade, offer.direct {
            // Do not mount an engine before the person has made a choice.
            snapshot = nil
            navigation.progress = nil
            presentHTTP(offer)
            phase = .failed
        }
    }

    private func presentHTTP(_ offer: HTTPDestination) {
        navigation.retryAddress = nil
        navigation.connectionFailure = nil
        navigation.failure = .unreachable
        navigation.httpOffer = offer
    }

    /// Returns the native view to borrow for the lifetime of this page.
    ///
    /// - Returns: The page view, created only when first displayed.
    func open() -> PlatformView {
        if phase == .loading {
            navigation.onFirstPresentation = { [weak self] in
                guard let self, phase == .loading else { return }
                snapshot = nil
                phase = .ready
            }
        }
        let view = engine.open { [weak self] success in
            self?.navigation.onFirstPresentation = nil
            self?.snapshot = nil
            self?.phase = success ? .ready : .failed
        }
        borrowedView = view
        return view
    }

    /// Yields the document’s first responder before a split changes sides or the command field opens.
    ///
    /// - Returns: False if the window refuses to move focus.
    func relinquishInput() -> Bool {
        #if os(macOS)
            guard let view = borrowedView, let window = NSApplication.shared.keyWindow,
                let responder = window.firstResponder as? NSView,
                responder === view || responder.isDescendant(of: view)
            else { return true }
            return window.makeFirstResponder(nil)
        #else
            borrowedView?.endEditing(true)
            return true
        #endif
    }

    /// Lets the visible document answer the keyboard once no control in its window does.
    func takeInput() {
        guard let page = borrowedView as? any ShieldedPage else { return }
        // The control that had the keyboard gives it up at the end of the current event.
        Task { page.takeFreeInput() }
    }

    /// Checks whether a browser warning can be presented in this window.
    ///
    /// - Parameter content: The current key window's content view.
    /// - Returns: Whether this page is mounted inside the supplied view.
    func isPresented(in content: PlatformView) -> Bool {
        borrowedView?.isDescendant(of: content) == true
    }

    /// The page's committed location and history controls.
    var navigation: PageNavigation { engine.status }

    /// Runs a native navigation command only after the first document has finished.
    ///
    /// Reload checks a default deferred during loading once, without replaying the original request.
    /// - Parameter command: A browser control action.
    func perform(_ command: PageCommand) {
        guard phase == .ready else { return }
        // The person moved on, so an earlier stop says nothing about the next page.
        navigation.isReopened = false
        #if PLUME_STORE
            engine.perform(command)
        #else
            if command == .reload, reloadCheck != nil { return }
            reloadCheck?.cancel()
            reloadCheck = nil
            let pending = navigation.engineOnReload
            navigation.engineOnReload = nil
            guard command == .reload, let pending, let choice = pending(), canFollowDefault(choice) else {
                engine.perform(command)
                return
            }
            let token = navigation.searchIdentity
            let location = navigation.location
            reloadCheck = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                let clean = await engine.allowsDefaultSwitch()
                guard !Task.isCancelled else { return }
                reloadCheck = nil
                guard navigation.searchIdentity == token, navigation.location == location, pending() === choice,
                    canFollowDefault(choice)
                else { return }
                if clean { swapEngine() } else { engine.perform(.reload) }
            }
        #endif
    }

    #if !PLUME_STORE
        /// Whether the committed secure page can reopen in the other engine.
        var canSwapEngine: Bool {
            phase == .ready && !navigation.isLoading && navigation.failure == nil && navigation.secureSite != nil
                && navigation.engines?.available == true && navigation.replacePage != nil && !navigation.passive
                && !navigation.showsDeviceAccess && navigation.finishAuthentication == nil
                && navigation.externalCallback == nil && !navigation.previewOnly
        }

        /// Reopens a stable, unedited Chromium page after a separate native confirmation.
        /// - Parameters:
        ///   - remember: Whether to also save a WebKit rule for the site. Nothing is saved if the page can't reopen.
        ///   - current: Rechecks the original tab after the engine reports its activity.
        /// - Returns: False if a call, form, transfer or intervening navigation needs the tab, or no rule fits.
        func reopenInWebKit(remember: Bool = false, while current: () -> Bool) async -> Bool {
            let token = navigation.searchIdentity
            guard current(), navigation.engine == .chromium, canSwapEngine, draft.isEmpty, output == nil,
                await engine.allowsDefaultSwitch(), !Task.isCancelled, token == navigation.searchIdentity,
                current(), navigation.engine == .chromium, canSwapEngine, draft.isEmpty, output == nil
            else { return false }
            if remember {
                guard let site = navigation.secureSite, navigation.engines?.set(.webKit, for: site) == true else {
                    return false
                }
            }
            swapEngine()
            return true
        }

        /// Whether the current site has a rule to change or room for a new one.
        var canRememberEngine: Bool { siteEngine != nil || navigation.engines?.hasRoom == true }

        /// Reopens the committed page in the other engine, for this tab only.
        ///
        /// The tab keeps the choice while it sleeps. A site rule or the space default applies again
        /// once the tab closes or Plume quits.
        func swapEngine() {
            guard canSwapEngine, case .web(let address, _) = navigation.location else { return }
            navigation.replacePage?(PageRestoration(address: address, engine: navigation.engine.other))
        }

        /// Applies a changed space default to the selected page without replaying a form or a pending load.
        ///
        /// A loading page waits for the next explicit reload. The stored check must not retain the page or its window.
        /// - Parameters:
        ///   - choice: The exact preference object belonging to the visible space.
        ///   - current: Rechecks the originating window and selection after inspecting the document.
        func followDefault(_ choice: EngineChoice, while current: @escaping () -> Bool) async {
            guard current(), !Task.isCancelled else { return }
            navigation.engineOnReload = nil
            let target = choice.standard
            guard navigation.engines === choice, target != navigation.engine else { return }
            if navigation.isLoading {
                // Remember the choice, never the provisional URL. Only Reload may consume it.
                navigation.engineOnReload = { [weak choice] in
                    guard current(), choice?.standard == target else { return nil }
                    return choice
                }
                return
            }
            let token = navigation.searchIdentity
            guard canFollowDefault(choice), await engine.allowsDefaultSwitch(), !Task.isCancelled, current(),
                navigation.searchIdentity == token, choice.standard == target, canFollowDefault(choice)
            else { return }
            swapEngine()
        }

        private func canFollowDefault(_ choice: EngineChoice) -> Bool {
            navigation.engines === choice && choice.standard != navigation.engine && canSwapEngine && siteMatch == nil
                && navigation.canPreview && navigation.peek == nil && !navigation.showingAlerts
                && navigation.video.floatingSite == nil && draft.isEmpty && output == nil
        }

        /// The current site's own engine rule, or nil when it follows the space.
        var siteEngine: EngineKind? {
            guard let site = navigation.secureSite else { return nil }
            return navigation.engines?.rule(for: site)
        }

        /// The rule that decides the current site, its own or a parent domain's, or nil when it follows the space.
        var siteMatch: EngineRule? {
            guard let site = navigation.secureSite else { return nil }
            return navigation.engines?.match(for: site)
        }

        /// The parent domain's rule that applies when the current site has none of its own.
        var inheritedEngine: EngineRule? {
            guard let site = navigation.secureSite else { return nil }
            return navigation.engines?.inherited(for: site)
        }

        /// Saves the current site's engine rule and reopens the page if its engine changes.
        ///
        /// - Parameter engine: The site's engine, or nil to follow the space.
        func setSiteEngine(_ engine: EngineKind?) {
            guard let site = navigation.secureSite, let engines = navigation.engines,
                case .web(let address, _) = navigation.location
            else { return }
            engines.set(engine, for: site)
            let wanted = engines.engine(for: address)
            if wanted != navigation.engine, canSwapEngine {
                navigation.replacePage?(PageRestoration(address: address, engine: wanted))
            }
        }

    #endif

    /// Repeats only the checked GET that failed, with normal trust validation.
    func retryFailure() {
        guard navigation.failure != .certificate, let address = navigation.retryAddress else { return }
        perform(.visit(address))
    }

    /// Whether the person can open the page again after its process ended.
    var canReopen: Bool {
        guard navigation.failure == .terminated, let stop = navigation.stop, !stop.isRepeated else { return false }
        return stop.address?.url.scheme?.lowercased() == "https" && navigation.reopen != nil
    }

    /// Opens a page again after its process ended, in the same tab and space.
    ///
    /// It is a new request for the address. A form is never sent again.
    ///
    /// - Parameter choice: What the person picked. The page stays stopped if hardened browsing can’t take effect.
    func reopen(_ choice: StopChoice) {
        guard canReopen, let stop = navigation.stop, let address = stop.address else { return }
        var engine = navigation.engine
        switch choice {
        case .retry: break
        case .harden: guard stop.harden?() == true else { return }
        #if !PLUME_STORE
            case .webKit: engine = .webKit
        #endif
        }
        _ = navigation.reopen?(PageRestoration(address: address, engine: engine, isReopened: true))
    }

    /// Opens the start page of a website that has no page at the requested address.
    ///
    /// - Parameter address: The start page from the answered request.
    func openSite(_ address: WebAddress) {
        guard navigation.failure == .notFound, navigation.missingSite == address else { return }
        if phase == .ready {
            _ = submit(address)
        } else {
            // The first page of a tab leaves no document behind, so the tab starts over.
            _ = navigation.reopen?(PageRestoration(address: address, engine: navigation.engine))
        }
    }

    /// Reveals the still-committed page after an unsuccessful navigation.
    func returnToPage() {
        guard phase == .ready else { return }
        navigation.failure = nil
        navigation.httpOffer = nil
        navigation.retryAddress = nil
        navigation.failed = false
    }

    /// Visits a submitted address or searches for a phrase.
    ///
    /// - Parameter text: The contents of the address field on Return.
    /// - Returns: False if the page is unavailable or the text could not safely become a request.
    func submit(_ text: String) -> Bool {
        guard phase != .failed, let address = SearchProviders.shared.submitted(text) else { return false }
        return submit(address)
    }

    /// Visits an address that Plume’s own controls already checked.
    ///
    /// The address keeps what the person typed. Turning it back into text would lose an explicit HTTP scheme.
    ///
    /// - Parameter address: The checked destination.
    /// - Returns: False if the page is unavailable or can’t leave now.
    func submit(_ address: WebAddress) -> Bool {
        guard phase != .failed else { return false }
        // Before the first document there is nothing to navigate. The tab starts over with the new address.
        guard phase == .ready else { return navigation.routeSubmission?(address) == true }
        if let offer = address.upgrade, offer.direct {
            guard !navigation.isLoading, !navigation.passive, !navigation.previewOnly,
                navigation.finishAuthentication == nil, navigation.externalCallback == nil
            else { return false }
            presentHTTP(offer)
            return true
        }
        if navigation.routeSubmission?(address) == true { return true }
        perform(.visit(address))
        return true
    }

    /// Opens the print panel for a website's own Print button, unless something else needs the window.
    func requestPrint() {
        guard output == nil, PageOutput.printing, phase == .ready, draft.isEmpty, !navigation.isLoading,
            navigation.failure == nil, navigation.panels.question == nil
        else { return }
        output = false
    }

    /// Presents the requested native panel and refuses to act on a replacement document.
    func presentOutput() async {
        guard let saving = output else { return }
        defer { output = nil }
        outputFailed = false
        guard phase == .ready, !navigation.isLoading, navigation.failure == nil,
            saving ? PageOutput.saving : PageOutput.printing, let page = borrowedView, FrontWindow.holds(page),
            // An iPad can have two windows in front, and only the page’s own may show the panel.
            let window = FrontWindow.of(page), let run = navigation.output?(window)
        else { outputFailed = true; return }
        #if os(macOS)
            if saving {
                guard let url = await PageOutput.destination(in: window) else { return }
                defer { url.stopAccessingSecurityScopedResource() }
                guard !Task.isCancelled else { return }
                outputFailed = await !run(url)
                return
            }
        #endif
        outputFailed = await !run(nil)
    }

    /// Drops the picture after two seconds or as soon as the visible wake is cancelled.
    func expirePicture() async {
        defer { snapshot = nil }
        guard picture != nil else { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
    }

    /// Checks whether this finished page can release its web view.
    ///
    /// - Parameter allowPicture: Whether this window permits snapshots.
    /// - Returns: The transferable state, or nil if busy or unavailable.
    func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
        guard phase == .ready, draft.isEmpty else { return nil }
        return await engine.prepareForSleep(allowPicture: allowPicture)
    }

    /// Stops the page and resets the tab for its next appearance.
    func close() {
        #if !PLUME_STORE
            reloadCheck?.cancel()
            reloadCheck = nil
            navigation.engineOnReload = nil
        #endif
        output = nil
        outputFailed = false
        #if os(macOS)
            finder.dismiss(on: navigation)
        #endif
        borrowedView = nil
        draft = ""
        snapshot = nil
        source = nil
        navigation.onFirstPresentation = nil
        engine.close()
        phase = .loading
    }
}
