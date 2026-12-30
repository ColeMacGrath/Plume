import AppKit
import XPC

/// A browser page drawn by Plume's Chromium engine.
///
/// Chromium runs in its own process (see ``ChromiumEngine``). This page keeps the same promises as
/// ``WebKitPage`` where the engine lets it: HTTPS only, with a one-use HTTP visit after the person
/// agrees; per-site scripts; no pop-up windows; links opened as Plume tabs; native dialogs and
/// menus. Everything the engine reports is treated as the page's word and checked again here.
final class ChromiumPage: PageEngine, ChromiumReceiver {
    let status = PageNavigation()

    /// Names this page in engine messages and in its private upload folder.
    ///
    /// A replaced browser gets a new name.
    private(set) var identifier = UUID().uuidString
    private let storage: WebKitStorage?
    private let proxySpaceID: UUID?
    private let space: String
    private let persistent: Bool
    /// The browsing profile this page belongs to.
    var context: ChromiumContext { ChromiumContext(space: space, memory: !persistent) }
    /// Whether new rules would have to load this page again.
    var live: Bool { created }
    private let assistant: Bool

    /// Allows status checks while the visible Chromium view is still loading.
    var visibleAssistantWindow: Bool {
        assistant && view?.isHiddenOrHasHiddenAncestor == false && view?.host?.occlusionState.contains(.visible) == true
    }

    /// Requires a visible, verified temporary document even when the client has focus.
    var visibleAssistantPage: Bool {
        guard visibleAssistantWindow, attached, created, !loading,
            case .web(let address, true) = status.location
        else { return false }
        return address.url == committed
    }
    private let isolatedVisit: HTTPDestination?
    private let chosenEngine: EngineKind?
    private var restoration: PageRestoration?
    private var view: ChromiumView?
    private var unavailable: NSView?
    private var report: ((Bool) -> Void)?
    private var created = false
    private var pendingSize: (width: Int64, height: Int64, scale: Double, rate: Int64)?
    private var lastSize: (width: Int64, height: Int64, scale: Double, rate: Int64)?
    private var attached = false
    private var hasDisplayedPage = false
    private var hasFrame = false
    private var loading = false
    /// Whether this document had the focus in a text field, and whether anything was typed since the last check.
    private var hasFields = false
    private var typedLogin = false
    private var loginAnswers: [String: CheckedContinuation<Bool?, Never>] = [:]
    private var mediaGeneration: UInt64 = 0
    private var committed: URL?
    /// The document whose picture is being copied, and how long the clipboard waits for it.
    private var copying: (document: URL, deadline: ContinuousClock.Instant)?
    /// Where copied pictures go.
    var pasteboard = NSPasteboard.general
    /// Shows a context menu and returns when it closes.
    var popUp: (NSMenu, NSEvent, NSView) -> Void = { NSMenu.popUpContextMenu($0, with: $1, for: $2) }
    /// Whether the next address may belong to another document.
    ///
    /// A script can also change the address in place.
    private var replacing = true
    /// Whether Chromium opened a document whose address hasn't been handled yet.
    private var opened = false
    private var upgrade: HTTPDestination?
    private var secureAttempt: URL?
    /// The address that was tried again after the engine held it back.
    private var heldRoute: URL?
    private var pendingAddress: WebAddress?
    private var finding: ((Bool) -> Void)?
    private var printing: (id: Int64, reply: CheckedContinuation<Bool, Never>)?
    private var printTimeout: Task<Void, Never>?
    private var dialogOpen = false
    private var signingIn = false
    private var fullScreen: ChromiumFullScreen?
    private var transfers: [Int64: ChromiumTransfer] = [:]
    private var transferGeneration = UUID()
    private var uploads: [ChromiumUpload] = []
    /// Where websites' positions come from, replaced by a fixed place in tests.
    var positions: any PositionSource = SiteLocation.source
    private lazy var place = SiteLocation(status: status, source: positions) { [weak self] in
        self?.sendLocation($2, to: $0, site: $1)
    }
    private var preparingUpload: Task<Void, Never>?

    private func releaseUpload() {
        preparingUpload?.cancel()
        preparingUpload = nil
        uploads.removeAll()
    }
    private struct DownloadRetry {
        let id: Int64
        let source: WebAddress
        let receiver: any TransferReceiver
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var downloadRetry: DownloadRetry?
    private var downloadRetryTimeout: Task<Void, Never>?
    private var generatedDownload: (id: Int64, task: Task<Void, Never>)?
    private var edited = false
    private var pictureRevision: Int64?
    private var pictureRequest: (id: Int64, reply: CheckedContinuation<Data?, Never>)?
    private var pictureTimeout: Task<Void, Never>?
    private var startFailure: Task<Void, Never>?
    private var navigationTask: Task<Void, Never>?
    private var lookup: Task<Void, Never>?
    private let threatCache = SafeBrowsing.Cache()
    private var checkedAddress: URL?
    private var attemptedAddress: URL?
    private var addressCheck: Task<Void, Never>?
    /// The rules in force when this browser started.
    private var rules: ChromiumProxyConfig?
    private var skipNextVisit = false
    /// Counts drops, so an abandoned one can’t end the next.
    private var drops = 0
    private var title: String?

    /// Creates an unopened Chromium page.
    ///
    /// - Parameters:
    ///   - storage: The space whose Chromium profile, zoom and link settings the page shares.
    ///   - space: The ordinary space, or nil for a private session's memory-only profile.
    ///   - restoration: The first destination and state from the same tab.
    ///   - assistant: Constrain the in-memory renderer to one validated main-frame URL.
    init(storage: WebKitStorage?, space: UUID?, restoration: PageRestoration?, assistant: Bool = false) {
        self.assistant = assistant
        isolatedVisit = restoration?.httpVisit
        chosenEngine = restoration?.engine
        self.storage = storage
        // Keep the owning space's proxy policy even during an isolated one-time HTTP visit.
        proxySpaceID = space ?? storage?.proxy?.spaceID
        // An HTTP visit always gets its own memory-only profile, as in WebKit pages.
        if let storage, space != nil, isolatedVisit == nil, !assistant,
            storage.engines.temporary || storage.engines.resetPending
        {
            self.space = storage.engines.memoryID
            persistent = false
        } else if let space, isolatedVisit == nil, !assistant {
            self.space = space.uuidString
            persistent = true
        } else {
            self.space = (isolatedVisit == nil ? storage?.chromiumSession : nil) ?? UUID().uuidString
            persistent = false
        }
        pendingAddress = restoration?.address
        self.restoration = restoration
        status.engine = .chromium
        if restoration?.address != nil { status.progress = 0.1 }
    }

    // MARK: PageEngine

    func open(report: @escaping (Bool) -> Void) -> NSView {
        if let view {
            // Another presentation takes the page, so full screen must not take it back.
            fullScreen?.abandon()
            return view
        }
        if let unavailable { return unavailable }
        guard storage?.opened(self) != false, ChromiumEngine.shared.attach(self, page: identifier) else {
            let placeholder = NSView()
            unavailable = placeholder
            startFailure = Task { [weak self] in
                guard !Task.isCancelled else { return }
                self?.status.progress = nil
                self?.status.retryAddress = self?.initialRetry
                self?.status.failure = .unavailable
                report(false)
            }
            return placeholder
        }
        attached = true
        self.report = report
        let page = ChromiumView()
        page.gestureOwner = status
        page.onTyping = { [weak self] in
            self?.edited = true
            self?.typedLogin = true
        }
        page.onLogin = { [weak self] kind in self?.askLogin(kind) }
        page.onPull = { [weak self] point, question in
            guard let self, created, committed != nil, !assistant else { return }
            ChromiumEngine.shared.send(ChromiumMessage.pull, page: identifier) {
                $0["id"] = Int64(question)
                $0["x"] = Double(point.x)
                $0["y"] = Double(point.y)
            }
        }
        if !assistant {
            status.login.fill = { [weak self] name, password, origin in
                let filled = await self?.requestLogin("fill") {
                    $0["name"] = name
                    $0["password"] = password
                    $0["origin"] = origin
                }
                if filled == true { self?.view?.resumeInput() }
                return filled == true
            }
            status.login.showsPassword = { [weak self] in await self?.requestLogin("asks") { _ in } }
        }
        page.send = { [weak self] operation, fill in self?.fromView(operation, fill) }
        page.onFirstFrame = { [weak self] in self?.firstFrame() }
        page.takesKeys = { [weak self] in self?.created == true && self?.status.failure == nil }
        page.onMenu = { [weak self] menu in self?.showMenu(menu) }
        page.canReceiveFiles = { [weak self] in
            guard let self else { return false }
            return canReceiveFiles
        }
        page.onDrop = { [weak self] item, place in self?.receive(item, at: place) }
        view = page
        status.tabPicture = { [weak self] temporary in
            guard temporary else { return nil }
            return await self?.cardPicture()
        }
        status.privacyStore = storage
        status.retryThreatCheck = { [weak self] in self?.retryCheck() }
        status.resumeThreatCheck = { [weak self] in self?.retryCheck(automatic: true) }
        status.clearChromiumSite = { [weak self] address in
            guard let self, attached, created, committed == address.url, status.secureSite != nil else { return false }
            return await ChromiumEngine.shared.clear(address.url, on: identifier)
        }
        status.proxyController = storage?.proxy?.controller
        status.proxySpaceID = proxySpaceID
        status.find = { [weak self] text, backwards, completion in
            guard let self, created, status.failure == nil, text.utf8.count <= 2048 else {
                completion(false)
                return
            }
            // The earlier answer can start the next search, so this one must already be in place.
            let earlier = finding
            finding = text.isEmpty ? nil : completion
            ChromiumEngine.shared.send(ChromiumMessage.find, page: identifier) {
                $0["text"] = text
                $0["forward"] = !backwards
                $0["next"] = true
            }
            earlier?(false)
            // Chromium only clears its marks then, and has nothing to report.
            if text.isEmpty { completion(false) }
        }
        status.output = { [weak self] window in self?.output(in: window) }
        status.changeZoom = { [weak self] direction in self?.changeZoom(direction) }
        status.canAnswer = { [weak self, weak page] in
            guard let self, let page, showsVerifiedSite(page),
                let content = NSApplication.shared.keyWindow?.contentView
            else { return false }
            return page.isDescendant(of: content)
        }
        status.stopCapture = { [weak self] in
            // CEF has no stop-stream API. Tear down the document even for a pending hardware grant.
            guard let self, attached else { return }
            fail(.callEnded)
        }
        status.stopLocation = { [weak self] in self?.place.refuse() }
        status.onPresenter = { [weak self] in self?.place.ask() }
        return page
    }

    func perform(_ command: PageCommand) {
        guard created, report != nil else { return }
        // An older leave or sign-in question must not answer for the new request.
        if dialogOpen || signingIn { status.panels.cancel() }
        upgrade = nil
        secureAttempt = nil
        if let isolatedVisit {
            switch command {
            case .visit(let address): status.replacePage?(PageRestoration(address: address))
            case .reload:
                if let address = WebAddress.submitted(isolatedVisit.plain) {
                    status.replacePage?(PageRestoration(address: address))
                }
            case .stop: ChromiumEngine.shared.send(ChromiumMessage.stop, page: identifier)
            case .back, .forward: break
            }
            return
        }
        switch command {
        case .visit(let address):
            guard NavigationPolicy.allows(address.url, mainFrame: true, allowsLocal: false) else {
                status.failed = true
                return
            }
            visit(address)
        case .back: ChromiumEngine.shared.send(ChromiumMessage.back, page: identifier)
        case .forward: ChromiumEngine.shared.send(ChromiumMessage.forward, page: identifier)
        case .reload: reloadWithProxyCheck()
        case .stop:
            navigationTask?.cancel()
            navigationTask = nil
            ChromiumEngine.shared.send(ChromiumMessage.stop, page: identifier)
            status.progress = nil
        }
    }

    func allowsDefaultSwitch() async -> Bool {
        attached && created && !loading && !edited && !dialogOpen && isolatedVisit == nil && transfers.isEmpty
            && downloadRetry == nil
    }

    func prepareForSleep(allowPicture: Bool) async -> PageRestoration? {
        guard isolatedVisit == nil, let view, hasDisplayedPage, report != nil, !loading, !status.isLoading,
            !status.failed, status.failure == nil, !dialogOpen, case .web(let address, _) = status.location
        else { return nil }
        // CEF cannot prove that an edited or script-driven document is safe to recreate.
        guard !edited, !status.runningScripts, !status.showsDeviceAccess, transfers.isEmpty,
            view.host?.firstResponder !== view
        else { return nil }
        return PageRestoration(
            address: address, engine: chosenEngine)
    }

    func close() {
        startFailure?.cancel()
        startFailure = nil
        navigationTask?.cancel()
        navigationTask = nil
        endSearch(found: false)
        forgetLogins()
        endRequests()
        fullScreen?.abandon()
        ChromeTabs.shared.closed(status)
        status.extensionFocus = nil
        status.openExtension = nil
        if attached { ChromiumEngine.shared.detach(page: identifier) }
        storage?.closed(self)
        attached = false
        created = false
        view?.clear()
        view = nil
        pendingSize = nil
        lastSize = nil
        unavailable = nil
        report = nil
        hasDisplayedPage = false
        hasFrame = false
        loading = false
        committed = nil
        replacing = true
        title = nil
        upgrade = nil
        secureAttempt = nil
        pendingAddress = nil
        dialogOpen = false
        skipNextVisit = false
        edited = false
        status.reset()
    }

    // MARK: Messages to the engine

    private func fromView(_ operation: String, _ fill: (inout XPCDictionary) -> Void) {
        guard attached else { return }
        if operation == ChromiumMessage.visible || operation == ChromiumMessage.covered {
            var change = XPCDictionary()
            fill(&change)
            let value: Bool? = change["value"]
            if operation == ChromiumMessage.visible {
                place.show(hidden: value == false)
            } else {
                place.show(covered: value == true)
            }
        }
        if operation == ChromiumMessage.resize {
            var size = XPCDictionary()
            fill(&size)
            if let width: Int64 = size["width"], let height: Int64 = size["height"], let scale: Double = size["scale"] {
                lastSize = (width, height, scale, size["rate"] ?? 60)
            }
        }
        if created {
            if operation == ChromiumMessage.edit || operation == ChromiumMessage.ime {
                edited = true
            }
            ChromiumEngine.shared.send(operation, page: identifier, fill)
            return
        }
        // The page is created once the view knows its size.
        guard operation == ChromiumMessage.resize, let lastSize else { return }
        pendingSize = lastSize
        if restoration != nil { create() }
    }

    private func create() {
        let address = restoration?.address
        let first: URL?
        var plain = false
        if let isolatedVisit, address?.url == isolatedVisit.plain {
            first = isolatedVisit.plain
            plain = true
        } else if let address, NavigationPolicy.allows(address.url, mainFrame: true, allowsLocal: false) {
            first = address.url
        } else {
            first = nil
        }
        restoration = nil
        guard let first else {
            startFailure = Task { [weak self] in self?.fail(.unavailable) }
            return
        }
        skipNextVisit = address != nil && !status.recordInitialVisit
        if let address, !plain { trackUpgrade(address) }
        loading = true
        status.awaitingSiteCommit = true
        status.progress = 0.1
        navigationTask?.cancel()
        navigationTask = Task { [weak self] in
            guard let self else { return }
            await status.scripts?.prepare()
            // The engine can start over while the rules are checked. A page created then would be lost with it.
            repeat {
                await ChromiumEngine.shared.waitForRestart(page: identifier)
                guard !Task.isCancelled, attached, await permitsNavigation(to: first) else { return }
            } while ChromiumEngine.shared.isRestarting
            guard !Task.isCancelled, attached, let size = pendingSize else { return }
            pendingSize = nil
            created = true
            // The rules go first, so the profile never opens anything without them.
            rules = (storage?.chromiumPolicy ?? .empty).rules
            sendRules(always: true)
            ChromiumEngine.shared.send(ChromiumMessage.create, page: identifier) {
                $0["space"] = self.space
                $0["private"] = !self.persistent
                $0["blockThirdParty"] =
                    self.proxySpaceID == nil || self.assistant || plain
                    || self.storage?.engines.blockThirdParty != false
                $0["url"] = "about:blank"
                if self.assistant { $0["assistantURL"] = first.absoluteString }
                $0["allowPeers"] = !self.assistant && !plain && self.mayStartCall
                $0["passkeys"] = !self.assistant && self.storage?.logins != nil
                $0["location"] = self.persistent && !self.assistant && !plain
                $0["scriptsEnabled"] = !self.assistant && !plain && self.status.scripts?.ready == true
                $0["width"] = size.width
                $0["height"] = size.height
                $0["scale"] = size.scale
                $0["rate"] = size.rate
                $0["visible"] = self.view?.host != nil && self.view?.isHiddenOrHasHiddenAncestor == false
            }
            view?.renewPage()
            if !plain {
                status.scripts?.chromiumPages.add(self)
                updateScripts()
            }
            // The browser gets ready meanwhile. Its first website must not open without the certificate list.
            await ChromiumEngine.shared.waitForSecurityList()
            guard !Task.isCancelled, attached, created, await permitsNavigation(to: first) else { return }
            ChromiumEngine.shared.send(ChromiumMessage.navigate, page: identifier) {
                $0["url"] = first.absoluteString
                $0["http"] = plain
            }
        }
    }

    private func visit(_ address: WebAddress) {
        status.httpOffer = nil
        status.failure = nil
        status.failed = false
        status.retryAddress = nil
        status.connectionFailure = nil
        pendingAddress = address
        trackUpgrade(address)
        loading = true
        status.awaitingSiteCommit = true
        status.progress = 0.1
        startNavigation(to: address.url, plain: false)
    }

    /// Follows new rules.
    ///
    /// A page that may be using another route loads again in a new browser.
    ///
    /// Its open connections can’t be moved to the new route, so they end with the old browser.
    func proxyRulesChanged() {
        guard attached, let bridge = storage?.proxy else { return }
        let controller = bridge.controller
        if controller.closed {
            status.proxyDecision = .blocked(controller.engine.lockedOut ? .storageUnavailable : .manualKillSwitch)
            fail(.proxyBlocked)
            return
        }
        if created, rules != bridge.chromiumPolicy.rules {
            guard isolatedVisit == nil, !assistant, lastSize != nil else {
                status.proxyDecision = .blocked(.routeChanged)
                fail(.proxyBlocked)
                return
            }
            let previous = identifier
            identifier = UUID().uuidString
            guard ChromiumEngine.shared.attach(self, page: identifier) else {
                identifier = previous
                fail(.terminated)
                return
            }
            for transfer in Array(transfers.values) { transfer.routingChanged() }
            transfers.removeAll()
            recreate()
            ChromiumEngine.shared.detach(page: previous)
        }
        if let activeURL = committed ?? pendingAddress?.url {
            status.proxyDecision = controller.decision(for: activeURL, spaceID: proxySpaceID)
        }
    }

    private func sendRules(always: Bool = false) {
        guard attached else { return }
        if let storage {
            storage.prepareChromium(context, always: always)
        } else if always {
            ChromiumEngine.shared.send(.empty, to: context)
        }
    }

    private func startNavigation(to url: URL, plain: Bool) {
        navigationTask?.cancel()
        navigationTask = Task { [weak self] in
            guard let self else { return }
            await ChromiumEngine.shared.waitForSecurityList()
            guard created, await permitsNavigation(to: url) else { return }
            sendRules()
            updateScripts()
            ChromiumEngine.shared.send(ChromiumMessage.navigate, page: identifier) {
                $0["url"] = url.absoluteString
                $0["http"] = plain
            }
        }
    }

    private func reloadWithProxyCheck() {
        updateScripts()
        guard let target = committed ?? pendingAddress?.url else { return }
        navigationTask?.cancel()
        navigationTask = Task { [weak self] in
            guard let self, created, await permitsNavigation(to: target) else { return }
            sendRules()
            status.awaitingSiteCommit = true
            ChromiumEngine.shared.send(ChromiumMessage.reload, page: identifier)
        }
    }

    private func permitsNavigation(to url: URL) async -> Bool {
        guard !Task.isCancelled, attached else { return false }
        guard let bridge = storage?.proxy else { return true }
        let decision = await bridge.checkedDecision(for: url)
        guard !Task.isCancelled, attached else { return false }
        status.proxyDecision = decision
        if case .blocked = decision {
            applyProxyBlock(decision)
            return false
        }
        guard bridge.openRoute(to: url, decision) else {
            applyProxyBlock(.blocked(.storageUnavailable))
            return false
        }
        return true
    }

    private func applyProxyBlock(_ decision: ProxyDecision) {
        upgrade = nil
        secureAttempt = nil
        status.httpOffer = nil
        status.connectionFailure = nil
        status.progress = nil
        loading = false
        status.proxyDecision = decision
        if !hasDisplayedPage {
            fail(.proxyBlocked)
        } else {
            status.failed = true
            status.failure = .proxyBlocked
            status.retryAddress = pendingAddress
        }
        status.armProxyRecovery()
        pendingAddress = nil
    }

    private func trackUpgrade(_ address: WebAddress) {
        guard !status.previewOnly, status.finishAuthentication == nil, status.externalCallback == nil,
            address.upgrade != nil || address.canReviewRouter
        else { return }
        upgrade = address.upgrade
        secureAttempt = HTTPDestination.requested(address.url)
    }

    /// Whether the engine has this page and it follows the space’s script rules.
    var receivesScripts: Bool { created && attached && isolatedVisit == nil }

    /// Sends a complete, bounded policy before loading and after each change.
    func updateScripts() {
        guard receivesScripts, let rules = status.scripts, rules.ready else { return }
        let sites = rules.restricted
        let array = xpc_array_create_empty()
        if sites.count <= 10_000 {
            for site in sites {
                unsafe xpc_array_append_value(array, xpc_string_create("https://" + site + "/"))
            }
        }
        ChromiumEngine.shared.send(ChromiumMessage.scripts, page: identifier) {
            $0["sites"] = XPCArray(array)
            $0["overflow"] = sites.count > 10_000
        }
    }

    private func endRequests() {
        place.end()
        lookup?.cancel()
        lookup = nil
        cancelAddressCheck()
        attemptedAddress = nil
        checkedAddress = nil
        releaseUpload()
        finishPicture(nil)
        finishPrinting(false)
        status.scripts?.chromiumPages.remove(self)
        transferGeneration = UUID()
        settleDownloadRetry(false)
        generatedDownload?.task.cancel()
        generatedDownload = nil
        for transfer in transfers.values { transfer.transportLost() }
        transfers.removeAll()
        endSearch(found: false)
    }

    // The answer can start the next search at once, so nothing may still point to this one.
    private func endSearch(found: Bool) {
        let search = finding
        finding = nil
        search?(found)
    }

    // MARK: Printing

    /// Binds a print or PDF request to the document now in the window.
    private func output(in window: NSWindow) -> ((URL?) async -> Bool)? {
        guard let view, view.host === window, showsVerifiedSite(view), !loading, let url = committed else { return nil }
        let document = status.searchIdentity
        let ready = { [weak self, weak view, weak window] in
            guard let self, let view, let window, view.host === window, window.isKeyWindow,
                window.attachedSheet == nil, showsVerifiedSite(view), !loading, !dialogOpen, committed == url
            else { return false }
            return status.searchIdentity == document && status.panels.question == nil && status.panels.popup == nil
        }
        return { [weak self, weak window] file in
            guard let self, let window, ready(), printing == nil,
                let folder = try? SessionDirectory(upload: identifier)
            else { return false }
            // The folder disappears once the bytes are read, saved or refused.
            defer { withExtendedLifetime(folder) {} }
            guard await layOut(url, in: folder), ready(),
                let data = await PagePrinting.finished(folder.url.appending(path: "Page.pdf"), file: file)
            else { return false }
            if file != nil { return true }
            guard ready(), let operation = PagePrinting.operation(data) else { return false }
            // AppKit takes an optional raw context. No pointer or callback crosses this boundary.
            unsafe operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            return true
        }
    }

    /// Asks Chromium to write the whole document as a PDF in one private folder.
    private func layOut(_ url: URL, in folder: SessionDirectory) async -> Bool {
        let handle = unsafe Darwin.open(folder.url.path(percentEncoded: false), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard handle >= 0 else { return false }
        defer { Darwin.close(handle) }
        let id = Int64.random(in: 1...Int64.max)
        let paper = NSPrintInfo.shared.paperSize
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                printing = (id, reply)
                printTimeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    if self?.printing?.id == id { self?.finishPrinting(false) }
                }
                ChromiumEngine.shared.send(ChromiumMessage.print, page: identifier) { message in
                    message["id"] = id
                    message["url"] = url.absoluteString
                    message["width"] = Double(paper.width / 72)
                    message["height"] = Double(paper.height / 72)
                    message.withUnsafeUnderlyingDictionary {
                        unsafe xpc_dictionary_set_fd($0, ChromiumMessage.directory, handle)
                    }
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                if self?.printing?.id == id { self?.finishPrinting(false) }
            }
        }
    }

    private func finishPrinting(_ written: Bool) {
        printTimeout?.cancel()
        printTimeout = nil
        let request = printing
        printing = nil
        request?.reply.resume(returning: written)
    }

    private func finishPicture(_ data: Data?) {
        pictureTimeout?.cancel()
        pictureTimeout = nil
        let request = pictureRequest
        pictureRequest = nil
        request?.reply.resume(returning: data)
    }

    private func cardPicture() async -> NSImage? {
        guard let document = status.pictureIdentity, let url = committed, let revision = pictureRevision,
            persistent, isolatedVisit == nil, !WebKitPage.signInAddress(url)
        else { return nil }
        func current() -> Bool {
            !Task.isCancelled && attached && created && hasFrame && !loading && revision == pictureRevision
                && !dialogOpen
                && committed == url && status.pictureIdentity == document && !status.awaitingSiteCommit
                && !status.proxyDecision.isFailClosed
        }
        guard current(), pictureRequest == nil else { return nil }
        let id = Int64.random(in: 1...Int64.max)
        let data: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                pictureRequest = (id, reply)
                pictureTimeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    if self?.pictureRequest?.id == id { self?.finishPicture(nil) }
                }
                ChromiumEngine.shared.send(ChromiumMessage.preview, page: identifier) {
                    $0["id"] = id
                    $0["revision"] = revision
                    $0["url"] = url.absoluteString
                }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                if self?.pictureRequest?.id == id { self?.finishPicture(nil) }
            }
        }
        guard current(), let data, let image = await Self.decodePicture(data), current() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    @concurrent private static func decodePicture(_ data: Data) async -> CGImage? {
        await IsolatedImage.preview.image(data)
    }

    private func changeZoom(_ direction: Int) {
        guard created, status.failure == nil, let index = SiteZoom.levels.firstIndex(of: status.zoom) else { return }
        let target = index + direction.signum()
        guard direction == 0 || SiteZoom.levels.indices.contains(target) else { return }
        status.zoom = direction == 0 ? 100 : SiteZoom.levels[target]
        if direction == 0 { view?.resetPinch() }
        sendZoom()
        if let site = zoomSite { storage?.zoom.set(status.zoom, for: site) }
    }

    private func sendZoom() {
        // Chromium's zoom level is a power of 1.2.
        let level = log(Double(status.zoom) / 100) / log(1.2)
        ChromiumEngine.shared.send(ChromiumMessage.zoom, page: identifier) { $0["level"] = level }
    }

    private var zoomSite: String? {
        guard case .web(let address, _) = status.location, address.url.scheme?.lowercased() == "https" else {
            return nil
        }
        return DeviceRequest.authority(address)
    }

    // MARK: Messages from the engine

    func receive(_ operation: String, _ message: ChromiumEvent) {
        guard report != nil else { return }
        switch operation {
        case "lookup": checkDestination(message)
        case "upload", "media": question(operation, message)
        case "mainNavigation":
            cancelAddressCheck()
            if signingIn { status.panels.cancel() }
            mediaGeneration &+= 1
            replacing = true
            status.awaitingSiteCommit = true
            place.leave()
            status.devices?.cancel(status)
            fullScreen?.leave()
        case "document":
            replacing = true
            opened = true
            forgetLogins()
        case ChromiumMessage.login: login(message)
        case ChromiumMessage.pull:
            guard let question = message.integer("id", in: 1...Int64(Int32.max)) else { return }
            status.pull.answer(message.flag("value") == true, to: Int(question))
        case ChromiumMessage.passkey: passkey(message)
        case ChromiumMessage.location: location(message)
        case ChromiumMessage.playback: status.playback.refuse()
        case ChromiumMessage.secret: view?.typesSecret = message.flag("value") == true
        case "callDocumentEnded":
            // CEF has already committed a replacement. Revoking would close the new page.
            status.chromiumCapture(video: false, audio: false)
        case "capture":
            guard let video = message.flag("video"), let audio = message.flag("audio") else { return }
            status.chromiumCapture(video: video, audio: audio)
        case "download", "progress", "controlRejected", "retryRejected": download(operation, message)
        case ChromiumMessage.preview:
            guard let id = message.integer("id", in: 1...Int64.max), pictureRequest?.id == id else { return }
            finishPicture(
                message.flag("allowed") == true && message.integer("revision", in: 1...Int64.max) == pictureRevision
                    ? message.preview : nil)
        case ChromiumMessage.frame: view?.show(message, popupFrame: false)
        case ChromiumMessage.popup: view?.show(message, popupFrame: true)
        case ChromiumMessage.fullScreen:
            if message.flag("value") == true { enterFullScreen() } else { fullScreen?.leave() }
        case ChromiumMessage.tab: reportTab(message)
        case ChromiumMessage.state:
            state(message)
            reportChange()
            place.ask()
        case ChromiumMessage.security:
            security(message)
            place.ask()
        case ChromiumMessage.failure: failure(message)
        case ChromiumMessage.blocked: blocked(message)
        case ChromiumMessage.cursor:
            if let type = message.integer("type", in: 0...100) {
                view?.setCursor(ChromiumView.cursor(message) ?? ChromiumView.cursor(type))
            }
        case ChromiumMessage.unusedKey:
            if let id = message.integer("id", in: 1...Int64.max) { view?.unused(id) }
        case ChromiumMessage.composition:
            let bound = Double(ChromiumMessage.viewPoints)
            if let x = message.number("x", in: -bound...bound),
                let y = message.number("y", in: -bound...bound),
                let width = message.number("width", in: 0...bound),
                let height = message.number("height", in: 0...bound)
            {
                view?.setComposition(NSRect(x: x, y: y, width: width, height: height))
            }
        case ChromiumMessage.openTab: openTab(message)
        case ChromiumMessage.dialog: dialog(message)
        case ChromiumMessage.dialogReply: status.panels.cancel()
        case ChromiumMessage.signIn: signIn(message)
        case ChromiumMessage.certificate: certificate(message)
        case ChromiumMessage.drag: view?.drag(message)
        case ChromiumMessage.menu: menu(message)
        case ChromiumMessage.copyImage: copied(message.picture)
        case ChromiumMessage.outline:
            if let change = message.outline { view?.reader.receive(change) }
            if let x = message.number("x", in: 0...1e8), let y = message.number("y", in: 0...1e8) {
                view?.reader.scrolled(to: CGPoint(x: x, y: y))
            }
        case ChromiumMessage.print:
            if let id = message.integer("id", in: 1...Int64.max) {
                if printing?.id == id { finishPrinting(message.flag("value") == true) }
            } else if let view, showsVerifiedSite(view), view.host?.isKeyWindow == true {
                status.onPrintRequest?()
            }
        case ChromiumMessage.findResult:
            endSearch(found: message.flag("found") == true)
        case ChromiumMessage.crashed: fail(.terminated)
        case ChromiumMessage.closed: fail(.unavailable)
        default: break
        }
    }

    /// Whether a UI test opened a document the Debug engine answers itself, which has no certificate to check.
    ///
    /// The reserved host can never reach a server. Release always returns false.
    private func offlineFixture(_ url: URL) -> Bool {
        #if DEBUG
            url.host() == "plume-call.invalid" && !persistent && CommandLine.arguments.contains("-uitest-chromium")
        #else
            false
        #endif
    }

    /// Expands the page only when Plume can name its site and nothing else needs an answer.
    private func enterFullScreen() {
        guard fullScreen == nil, !assistant, isolatedVisit == nil, created, hasDisplayedPage, let view,
            !view.isHiddenOrHasHiddenAncestor, let window = view.host, window.isKeyWindow,
            let site = status.fullScreenSite(at: committed), let makeNotice = status.makeFullScreenNotice
        else { return endWebsiteFullScreen() }
        status.devices?.cancel(status)
        let exit: () -> Void = { [weak self] in self?.fullScreen?.leave() }
        fullScreen = ChromiumFullScreen(
            page: view, notice: makeNotice(site, status.secureSite != nil, exit)
        ) { [weak self] in
            guard let self else { return }
            fullScreen = nil
            status.exitWebsite = nil
            endWebsiteFullScreen()
        }
        guard fullScreen != nil else { return endWebsiteFullScreen() }
        status.exitWebsite = exit
    }

    private func endWebsiteFullScreen() {
        guard created, attached else { return }
        ChromiumEngine.shared.send(ChromiumMessage.fullScreen, page: identifier)
    }

    func engineEnded() {
        attached = false
        created = false
        ChromeTabs.shared.closed(status)
        fail(.terminated)
    }

    func engineRestarting() {
        guard attached, isolatedVisit == nil, !assistant, lastSize != nil else {
            engineEnded()
            return
        }
        recreate()
    }

    private func recreate() {
        ChromeTabs.shared.closed(status)
        // A page that never opened keeps its pending address, and its creation is already waiting.
        guard created else { return }
        navigationTask?.cancel()
        navigationTask = nil
        endRequests()
        fullScreen?.leave()
        status.endCall()
        created = false
        guard let address = pendingAddress ?? committed.flatMap(WebAddress.init) else {
            engineEnded()
            return
        }
        // The last frame stays visible, faded, until the new engine draws the page again.
        view?.awaitPage()
        restoration = PageRestoration(address: address, engine: chosenEngine)
        pendingAddress = address
        pendingSize = lastSize
        committed = nil
        edited = false
        dialogOpen = false
        status.panels.cancel()
        create()
        skipNextVisit = true
    }

    // Extensions see only saved tabs in ordinary windows.
    private func reportTab(_ message: ChromiumEvent) {
        guard persistent, isolatedVisit == nil, !assistant, let window = status.extensionWindow,
            let id = message.integer("id", in: 1...Int64(Int32.max))
        else { return }
        ChromeTabs.shared.opened(
            status, id: Int(id), window: window, space: space, picture: { [weak self] in self?.view?.picture() }
        ) { [weak self] command in
            self?.perform(command)
        }
        view?.onExtensionKeys = { [weak self] event in self?.runCommand(event) ?? false }
        status.extensionFocus = { [weak self] focused in
            if let self { ChromeTabs.shared.select(status, focused: focused) }
        }
        status.openExtension = { [weak self] client, clicked in self?.openPopup(of: client, clicked: clicked) ?? false }
    }

    // An extension’s own keys, only for the page that the person is looking at.
    private func runCommand(_ event: NSEvent) -> Bool {
        guard created, status.extensionWindow != nil, status.peek == nil, let keys = ChromeShortcut(event) else {
            return false
        }
        let store = ChromeStore.shared
        // The browser’s own keys always win, also in a menu that changed since.
        guard let owner = store.keyOwners()[keys], let item = store.items.first(where: { $0.id == owner.id }),
            !keys.isTaken(in: NSApplication.shared.mainMenu)
        else { return false }
        // A held key counts once.
        guard !event.isARepeat else { return true }
        if owner.command == ChromeExtension.Command.button { return openPopup(of: item.current, clicked: true) }
        ChromeTabs.shared.press(owner.command, of: item.current, on: status)
        return true
    }

    // Only the person’s own click shares the page with the extension.
    private func openPopup(of client: ChromeExtension, clicked: Bool) -> Bool {
        guard let view, view.host != nil, let storage, let owner = UUID(uuidString: space), created,
            status.peek == nil
        else { return false }
        let button = ChromeTabs.shared.button(client, on: status)
        guard button.enabled else { return false }
        guard let path = button.popup, !path.isEmpty else {
            if clicked { ChromeTabs.shared.click(client, on: status) }
            return clicked
        }
        guard clicked || !ChromePopup.shared.isOpen else { return false }
        if clicked { ChromeTabs.shared.grant(client, on: status) }
        let panel = ChromePanel(client, path: path, space: owner, storage: storage, popup: true)
        return ChromePopup.shared.show(panel, from: view, keyboard: clicked) { [weak self] address in
            _ = self?.status.openClickedTab?(address)
        }
    }

    // Chrome groups two or more items of one extension under its name.
    private func addExtensionItems(to menu: NSMenu, for item: ChromiumMenu) {
        guard persistent, status.extensionWindow != nil, item.document == nil || item.document == committed else {
            return
        }
        // The menu of an embedded website names no document. Either way a choice counts only for this page.
        let document = committed
        var contexts: Set<String> = []
        var details: [String: Any] = ["editable": item.editable]
        if let link = item.link {
            contexts.insert("link")
            details["linkUrl"] = link.url.absoluteString
        }
        if let image = item.image {
            contexts.insert("image")
            details["mediaType"] = "image"
            details["srcUrl"] = image.url.absoluteString
        }
        if !item.selection.isEmpty {
            contexts.insert("selection")
            details["selectionText"] = item.selection
        }
        if item.editable { contexts.insert("editable") }
        if contexts.isEmpty { contexts.insert("page") }
        for client in ChromeStore.shared.items.filter(\.choice.enabled).map(\.current) {
            let items = ChromeTabs.shared.items(client, on: status, contexts: contexts)
            guard !items.isEmpty else { continue }
            func entries(under parent: String?) -> [NSMenuItem] {
                items.filter { $0.parent == parent }.map { entry in
                    if entry.kind == "separator" { return .separator() }
                    let selection = PageQuestion.clean(String(item.selection.prefix(48)))
                    let title = entry.title.replacing("%s", with: selection)
                    let action = ChromiumMenuAction(title) { [weak self] in
                        guard let self, created, committed == document else { return }
                        ChromeTabs.shared.choose(entry, of: client, on: status, details: details)
                    }
                    action.item.state = entry.checked ? .on : .off
                    action.item.isEnabled = entry.enabled
                    let children = entries(under: entry.id)
                    if !children.isEmpty {
                        let submenu = NSMenu(title: title)
                        submenu.autoenablesItems = false
                        submenu.items = children
                        action.item.submenu = submenu
                    }
                    return action.item
                }
            }
            let top = entries(under: nil)
            guard !top.isEmpty else { continue }
            if top.count == 1 {
                menu.addItem(top[0])
            } else {
                let group = NSMenuItem(title: client.name, action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: client.name)
                submenu.autoenablesItems = false
                submenu.items = top
                group.submenu = submenu
                menu.addItem(group)
            }
        }
    }

    private func reportChange() {
        guard status.extensionWindow != nil, persistent else { return }
        ChromeTabs.shared.changed(status, url: committed, title: title ?? "", loading: loading)
    }

    private func state(_ message: ChromiumEvent) {
        if let back = message.flag("back") { status.canGoBack = back }
        if let forward = message.flag("forward") { status.canGoForward = forward }
        // The bootstrap about:blank can finish before the requested page starts.
        if let busy = message.flag("loading"), busy || committed != nil {
            loading = busy
            if busy {
                pictureRevision = nil
                finishPicture(nil)
                // Subframes also trigger loading. Only mainNavigation retires a pending decision.
                startFailure?.cancel()
                startFailure = nil
                if status.progress == nil { status.progress = 0.1 }
                status.failed = false
            } else {
                finishLoad(downloadHandoff: message.flag("downloadHandoff") == true)
            }
        }
        if loading, let progress = message.number("progress", in: 0...1) {
            status.progress = max(progress, 0.1)
        }
        if let url = message.url() {
            // Continuing a call also requires CEF to confirm the original grant is still live.
            let proof = status.hasCall ? "secureCall" : "secure"
            commit(url, verified: message.flag(proof) == true || offlineFixture(url))
        }
        if let title = message.string("title", limit: ChromiumMessage.title),
            committed != nil, status.failure == nil
        {
            self.title = title
            status.decoration.rename(title)
            view?.setAccessibilityValue(title)
        }
    }

    /// Ignores only a fragment, which never reaches the HTTP request or Google hash expressions.
    static func sameDestination(_ checked: URL?, _ committed: URL) -> Bool {
        guard let checked else { return false }
        return checked.absoluteString.prefix { $0 != "#" } == committed.absoluteString.prefix { $0 != "#" }
    }

    private func cancelAddressCheck() {
        guard let addressCheck else { return }
        addressCheck.cancel()
        self.addressCheck = nil
        status.checkingThreat = false
        status.automaticThreatCheck = false
    }

    // A history update can commit a different URL without a network request.
    // Never replace the task holding CEF's navigation callback with a sidebar check.
    private func retryCheck(automatic: Bool = false) {
        guard !status.checkingThreat, !assistant, isolatedVisit == nil, created, attached,
            let bridge = storage?.proxy, let url = committed, url.scheme == "https",
            !status.awaitingSiteCommit, status.failure == nil, SafeBrowsing.shared.enabled,
            automatic || status.canAnswerDevice
        else { return }
        let identity = status.searchIdentity
        let revision = bridge.revision
        status.automaticThreatCheck = automatic
        status.checkingThreat = true
        addressCheck = Task { [weak self] in
            if automatic {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    addressCheck = nil
                    status.checkingThreat = false
                    status.automaticThreatCheck = false
                }
            }
            guard attached, created, committed == url, status.searchIdentity == identity,
                !status.awaitingSiteCommit, revision == bridge.revision
            else { return }
            let match = await SafeBrowsing.shared.threat(url, bridge: bridge, cache: threatCache)
            guard !Task.isCancelled, attached, created, committed == url,
                status.searchIdentity == identity, !status.awaitingSiteCommit,
                revision == bridge.revision
            else { return }
            if match == true { fail(.suspectedThreat); return }
            status.threatFailure = threatCache.failure
            status.threatChecked = match == false
            attemptedAddress = url
            checkedAddress = match == false ? url : nil
        }
    }

    private func checkDestination(_ message: ChromiumEvent) {
        guard let id = message.integer("id", in: 1...Int64.max), let url = message.url(),
            url.scheme == "https", WebAddress(url) != nil, attached, created
        else { fail(.unavailable); return }
        // A one-time HTTP visit ends at its own site, as in WebKit. Another page belongs in the space, with its checks.
        if isolatedVisit != nil {
            ChromiumEngine.shared.send("lookupReply", page: identifier) {
                $0["id"] = id
                $0["allow"] = false
            }
            if !hasDisplayedPage { fail(.unavailable) }
            return
        }
        cancelAddressCheck()
        lookup?.cancel()
        attemptedAddress = url
        status.checkingThreat = true
        checkedAddress = nil
        let bridge = storage?.proxy
        let revision = bridge?.revision
        lookup = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            var match: Bool?
            if let bridge, !assistant {
                match = await SafeBrowsing.shared.threat(url, bridge: bridge, cache: threatCache)
            }
            guard attached, created, !Task.isCancelled else { return }
            status.checkingThreat = false
            if revision != bridge?.revision {
                status.proxyDecision = .blocked(.routeChanged)
                fail(.proxyBlocked)
                return
            }
            if match == true {
                fail(.suspectedThreat)
                return
            }
            // The page on screen keeps its own result until this one replaces it.
            if match == false { checkedAddress = url }
            ChromiumEngine.shared.send("lookupReply", page: identifier) {
                $0["id"] = id
                $0["allow"] = true
            }
        }
    }

    private func commit(_ url: URL, verified: Bool) {
        defer { replacing = false }
        // A reload opens a new document at the same address. It must not keep the old one's permissions.
        guard url != committed || opened else { return }
        opened = false
        let location = PageLocation.committed(url, trusted: verified, encrypted: verified)
        guard location != .empty else { return }
        if location == .local, committed == nil { return }
        startFailure?.cancel()
        startFailure = nil
        // Meeting and mail sites rewrite the address of a live document. Keep its title, edits, uploads
        // and any open device question unless another document or site takes over.
        let replaced = replacing || committed.flatMap(WebAddress.init)?.authority != WebAddress(url)?.authority
        cancelAddressCheck()
        if let committed, WebAddress(committed)?.authority != WebAddress(url)?.authority { view?.leaveSite() }
        committed = url
        status.threatChecked = Self.sameDestination(checkedAddress, url)
        let unchecked = !status.threatChecked && !Self.sameDestination(attemptedAddress, url)
        if !status.threatChecked { status.threatFailure = unchecked ? .pending : threatCache.failure }
        upgrade = nil
        secureAttempt = nil
        if replaced { replaceDocument() }
        status.showingScripts = false
        status.runningScripts = ScriptPolicy.allows(url, using: status.scripts)
        if let controller = storage?.proxy?.controller {
            status.proxyDecision = controller.decision(for: url, spaceID: proxySpaceID)
        }
        status.location = location
        status.awaitingSiteCommit = false
        if unchecked { retryCheck(automatic: true) }
        status.zoom = storage?.zoom.percent(for: zoomSite) ?? 100
        view?.resetPinch()
        if status.zoom != 100 { sendZoom() }
        if case .web(let address, _) = location, let rules = status.scripts {
            let site = DeviceRequest.authority(address)
            status.showingScripts = rules.unsavedBlocks.contains(site) || rules.failedSite == site
        }
        presentIfReady()
    }

    private func replaceDocument() {
        mediaGeneration &+= 1
        place.replaced()
        edited = false
        title = nil
        releaseUpload()
        status.decoration.clear()
        status.replacedDocument()
    }

    private func security(_ message: ChromiumEvent) {
        guard let url = message.url(), url == committed,
            case .web(let address, _) = status.location, address.url == url
        else { return }
        let secure = message.flag("secure") == true || offlineFixture(url)
        pictureRevision = secure ? message.integer("revision", in: 1...Int64.max) : nil
        status.location = .committed(address, trusted: secure, encrypted: secure)
        status.awaitingSiteCommit = false
        presentIfReady()
    }

    private func finishLoad(downloadHandoff: Bool = false) {
        status.progress = nil
        guard committed != nil else { return }
        status.playback.finished()
        presentIfReady()
        guard hasDisplayedPage else { return }
        status.login.finished()
        if downloadHandoff || skipNextVisit {
            skipNextVisit = false
        } else if let visit = status.onVisit, case .web(let address, _) = status.location,
            address.url.scheme?.lowercased() == "https", status.failure == nil
        {
            visit(address, title)
        }
        pendingAddress = nil
    }

    private func firstFrame() {
        hasFrame = true
        presentIfReady()
        place.ask()
    }

    private func presentIfReady() {
        guard !hasDisplayedPage, hasFrame, committed != nil, status.failure == nil else { return }
        if case .web = status.location, status.secureSite == nil, isolatedVisit == nil { return }
        hasDisplayedPage = true
        status.onFirstPresentation?()
        status.onFirstPresentation = nil
        report?(true)
    }

    private func failure(_ message: ChromiumEvent) {
        guard let code = message.integer("code", in: -10_000...0) else { return }
        let url = message.url()
        // An aborted first request can be followed immediately by a replacement.
        // Ignore cancelled subrequests and never resubmit anything automatically.
        if code == -3 {
            // Plume itself stopped a redirect to ask about an app that waits for it.
            guard status.panels.question?.kind != .localApp else { return }
            guard committed == nil, let url, let original = pendingAddress?.url else { return }
            // Chromium adds a slash to a host-only submission, including before a query.
            if url != original {
                guard var parts = URLComponents(url: original, resolvingAgainstBaseURL: false),
                    parts.path.isEmpty
                else { return }
                parts.path = "/"
                guard parts.url == url else { return }
            }
            startFailure?.cancel()
            // Queuing behind other tabs on the main actor must not restart the grace period.
            let deadline = ContinuousClock.now + .milliseconds(250)
            startFailure = Task { [weak self] in
                if .now < deadline {
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                }
                guard let self, !Task.isCancelled, committed == nil, report != nil else { return }
                fail(.unavailable)
            }
            return
        }
        var reason = Self.reason(code)
        // The process that reports this is trusted with the address, but a page without a checked server gets no link.
        let missingSite =
            code == -379 && message.integer("status", in: 100...599) == 404 && !assistant && !status.previewOnly
                && status.finishAuthentication == nil && status.externalCallback == nil
            ? url.flatMap(PageFailure.start(of:)) : nil
        if missingSite != nil { reason = .notFound }
        let proxyDecision: ProxyDecision? =
            if let controller = storage?.proxy?.controller {
                if controller.lockedOut {
                    .blocked(.storageUnavailable)
                } else if controller.configuration.manualKillSwitch {
                    .blocked(.manualKillSwitch)
                } else if let target = url ?? pendingAddress?.url {
                    controller.decision(for: target, spaceID: proxySpaceID)
                } else {
                    nil
                }
            } else {
                nil
            }
        let proxyFailure =
            Self.isProxyError(code)
            || (reason == .unreachable && proxyDecision?.isFailClosed == true)
        if proxyFailure {
            reason = .proxyBlocked
            if Self.isProxyError(code), case .proxy(let endpoint, _) = proxyDecision {
                status.proxyDecision = .blocked(.proxyUnreachable(endpoint.displayAddress))
            } else if let proxyDecision {
                status.proxyDecision = proxyDecision
            }
        }
        var offer: HTTPDestination?
        var review: HTTPDestination?
        if !proxyFailure, proxyDecision?.isFailClosed != true, let url, let secureAttempt,
            HTTPDestination.same(HTTPDestination.requested(url), secureAttempt), !status.passive, !status.previewOnly,
            status.finishAuthentication == nil, status.externalCallback == nil, status.replacePage != nil
        {
            if upgrade?.secure == secureAttempt, Self.permitsHTTP(code) { offer = upgrade }
            if reason == .certificate || (upgrade == nil && Self.permitsHTTP(code)),
                Self.connection(code) != .client,
                pendingAddress.map({ HTTPDestination.requested($0.url) }) == secureAttempt
            {
                review = pendingAddress?.routerReview
            }
        }
        upgrade = nil
        secureAttempt = nil
        status.progress = nil
        loading = false
        guard let reason else { return }
        if !hasDisplayedPage {
            fail(reason)
        } else {
            status.failed = true
            status.failure = reason
            status.retryAddress = reason == .certificate ? nil : pendingAddress
        }
        status.connectionFailure = proxyFailure ? nil : Self.connection(code)
        if let offer {
            status.failure = .unreachable
            status.connectionFailure = nil
            status.httpOffer = offer
        } else {
            status.offerRouterReview(review, failed: url)
        }
        status.missingSite = missingSite
        status.missingHTTPS =
            !proxyFailure && reason == .unreachable && Self.permitsHTTP(code)
            && pendingAddress?.askedForHTTP == true && url == pendingAddress?.url
        // Another try keeps the explanation if it fails again. A public site never carries an HTTP offer.
        if status.missingHTTPS, status.retryAddress != nil { status.retryAddress = pendingAddress }
        pendingAddress = nil
    }

    private func blocked(_ message: ChromiumEvent) {
        guard let reason = message.string("reason", limit: 32) else { return }
        switch reason {
        case "insecure":
            // An app on this Mac may be waiting for the end of its sign-in. It can’t answer over HTTPS.
            if let url = message.url(), !assistant, !status.previewOnly,
                status.returnToLocalApp(url, open: { [weak self] in self?.visit($0) })
            {
                return
            }
            // A plain HTTP link: try it over HTTPS first, as WebKit pages do.
            if let url = message.url(), let address = WebAddress.submitted(url, typed: false),
                status.failure == nil, isolatedVisit == nil
            {
                visit(address)
            }
        case "proxy":
            openHeldRoute(message.url())
        case "download":
            status.failed = true
        default:
            status.failed = true
        }
    }

    // The engine holds back an address when a rule about its path blocks it or needs a proxy for its website.
    private func openHeldRoute(_ url: URL?) {
        guard let bridge = storage?.proxy else { return applyProxyBlock(.blocked(.storageUnavailable)) }
        let decision = url.map { bridge.controller.decision(for: $0, spaceID: proxySpaceID) }
        if case .proxy = decision, let address = url.flatMap(WebAddress.init), heldRoute != address.url {
            // Once is enough. A second refusal means that the engine doesn’t agree, so the page stays closed.
            heldRoute = address.url
            visit(address)
            return
        }
        if let decision, decision.isFailClosed { return applyProxyBlock(decision) }
        applyProxyBlock(.blocked(bridge.controller.closed ? .manualKillSwitch : .storageUnavailable))
    }

    private var openings: [ContinuousClock.Instant] = []

    private func openTab(_ message: ChromiumEvent) {
        guard let url = message.url(), status.canAnswerDevice, status.secureSite != nil,
            let link = WebAddress(url).flatMap({ $0.url.scheme == "https" ? $0 : WebAddress.submitted(url) })
        else { return }
        // Nobody opens this many by hand. A broken page or engine must not fill the window with tabs.
        openings.removeAll { $0 < .now - .seconds(2) }
        guard openings.count < 10 else { return }
        openings.append(.now)
        let target = storage?.links.cleans(status.secureSite ?? "") == false ? link : LinkPrivacy.clean(link)
        if message.flag("background") == true {
            _ = status.openBackgroundTab?(target)
        } else if status.openClickedTab?(target) != true {
            _ = status.openBackgroundTab?(target)
        }
    }

    private var mayStartCall: Bool {
        guard let proxy = storage?.proxy else { return true }
        // A preference readback alone does not attest the ICE route.
        return !proxy.restrictPeers && proxy.controller.configuration.permits(.calls, in: proxySpaceID)
    }

    private func question(_ operation: String, _ message: ChromiumEvent) {
        guard let id = message.integer("id", in: 1...Int64.max) else { return }
        let reply: (Bool, ChromiumUpload?) -> Void = { [identifier] accept, selection in
            ChromiumEngine.shared.send("answer", page: identifier) { answer in
                answer["id"] = id
                answer["accept"] = accept
                if accept { selection?.attach(to: &answer) }
            }
        }
        guard status.canAnswerDevice, let site = status.secureSite, let url = message.url(),
            url.scheme == "https", let source = WebAddress(url), DeviceRequest.authority(source) == site
        else { return reply(false, nil) }
        if operation == "upload" {
            // Frames and live connections can keep a finished page loading.
            guard url == committed, let window = view?.host, let multiple = message.flag("multiple")
            else { return reply(false, nil) }
            let document = status.searchIdentity
            let generation = transferGeneration
            status.selectFiles(in: window, site: site, multiple: multiple) { [weak self] files in
                guard let self, let files, document == status.searchIdentity, generation == transferGeneration
                else { return reply(false, nil) }
                stage(files, site: site, url: url, while: { [weak self] in self?.status.canAnswerDevice == true }) {
                    reply($0 != nil, $0)
                }
            }
            return
        }
        guard mayStartCall, let presenter = status.devices, let mask = message.integer("devices", in: 1...8),
            let resource = DeviceRequest.Resource.chromium(mask),
            let request = DeviceRequest(
                location: status.location, origin: site, frame: site, embedded: false,
                resource: resource)
        else { return reply(false, nil) }
        let document = status.searchIdentity
        let generation = mediaGeneration
        guard resource != .both || status.canRequestBothDevices() else { return reply(false, nil) }
        presenter.request(request, on: status) { [weak self, weak presenter] allowed in
            guard allowed else { return reply(false, nil) }
            Task { @MainActor [weak self, weak presenter] in
                guard let self, let presenter, mayStartCall, status.searchIdentity == document,
                    generation == mediaGeneration, status.devices === presenter,
                    await status.authorizeHardware(request), generation == mediaGeneration,
                    mayStartCall, attached, created, status.beginCall(request)
                else { return reply(false, nil) }
                if resource != .screen { view?.resumeInput() }
                reply(true, nil)
            }
        }
    }

    /// Copies approved files for the current document, then checks that nothing changed meanwhile.
    ///
    /// - Parameters:
    ///   - files: Files the person chose or dropped here.
    ///   - site: The verified site that receives them.
    ///   - url: Its committed address.
    ///   - allowed: Whether the page may still receive them, checked after copying.
    ///   - done: Receives the copies, or nil when the page changed or a file can't be used.
    private func stage(
        _ files: [URL], site: String, url: URL, while allowed: @escaping () -> Bool,
        done: @escaping (ChromiumUpload?) -> Void
    ) {
        // A mail or meeting page can stay open all day, so allow many small selections.
        guard uploads.count < 256, let inputs = ChromiumUpload.capture(files) else { return done(nil) }
        let document = status.searchIdentity
        let generation = transferGeneration
        let budget = uploads.reduce(Int64(2_147_483_648)) { $0 - $1.byteCount }
        preparingUpload?.cancel()
        preparingUpload = Task { [weak self, identifier] in
            guard let selection = try? await ChromiumUpload.prepare(inputs, page: identifier, budget: budget),
                let self, !Task.isCancelled, generation == transferGeneration,
                status.searchIdentity == document, allowed(), status.secureSite == site,
                committed == url, attached
            else { return done(nil) }
            uploads.append(selection)
            done(selection)
        }
    }

    /// Whether this view shows the committed page of the site named in the address field.
    private func showsVerifiedSite(_ page: ChromiumView) -> Bool {
        guard view === page, report != nil, created, !status.awaitingSiteCommit, !status.passive,
            !status.previewOnly, status.peek == nil, status.exitWebsite == nil, status.failure == nil,
            !page.isHiddenOrHasHiddenAncestor, let committed, let address = WebAddress(committed),
            committed.scheme == "https"
        else { return false }
        return status.secureSite == DeviceRequest.authority(address)
    }

    /// Whether files from another app may be dropped on the page.
    ///
    /// The other app is active during a drag, so this asks for a visible page instead of the active window.
    private var canReceiveFiles: Bool {
        guard let view, view.host?.isVisible == true, !assistant, isolatedVisit == nil else { return false }
        return status.undisturbed && showsVerifiedSite(view)
    }

    /// Tells the page that an item above it left without being dropped.
    private func cancelDrop() {
        ChromiumEngine.shared.send(ChromiumMessage.drag, page: identifier) { $0["kind"] = "exit" }
    }

    /// Delivers whatever was dropped on the page.
    private func receive(_ item: ChromiumDrop, at place: CGPoint) {
        switch item {
        case .files(let files): receiveFiles(files, at: place)
        case .promises(let promises): collect(promises, at: place)
        case .words(let link, let title, let text):
            guard canReceiveFiles, let url = committed, attached else { return cancelDrop() }
            ChromiumEngine.shared.send(ChromiumMessage.drag, page: identifier) {
                $0["kind"] = "drop"
                $0["url"] = url.absoluteString
                $0["x"] = max(0, Double(place.x))
                $0["y"] = max(0, Double(place.y))
                if let link { $0["link"] = link.url.absoluteString }
                if let title { $0["title"] = title }
                if let text { $0["text"] = text }
            }
        }
    }

    /// Waits until the other app has written its files into a private folder, then delivers them to the same document.
    private func collect(_ promises: [NSFilePromiseReceiver], at place: CGPoint) {
        guard canReceiveFiles, let folder = try? SessionDirectory(upload: identifier) else { return cancelDrop() }
        let document = status.searchIdentity
        let queue = OperationQueue()
        let (files, written) = AsyncStream.makeStream(of: URL?.self)
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder.url, options: [:], operationQueue: queue) { url, error in
                written.yield(error == nil ? url : nil)
            }
        }
        // The other app may never write what it promised.
        let limit = Task {
            try? await Task.sleep(for: .seconds(60))
            written.finish()
        }
        Task { [weak self] in
            defer { limit.cancel() }
            var found: [URL] = []
            var complete = false
            for await file in files {
                // The other app chooses the names, so a file elsewhere could be one it can’t read itself.
                guard let file, folder.holds(file), found.count < 64 else { break }
                found.append(file)
                // A receiver knows how many files it promised only after it was asked for them.
                complete = found.count == promises.reduce(0) { $0 + max(1, $1.fileNames.count) }
                if complete { break }
            }
            // The private copies are opened before this folder goes away.
            defer { withExtendedLifetime(folder) {} }
            guard let self, status.searchIdentity == document else { return }
            guard complete else { return cancelDrop() }
            receiveFiles(found, at: place)
        }
    }

    /// Delivers files dropped on the page as private copies.
    private func receiveFiles(_ files: [URL], at place: CGPoint) {
        guard canReceiveFiles, let site = status.secureSite, let url = committed, attached else { return cancelDrop() }
        drops &+= 1
        stage(files, site: site, url: url, while: { [weak self] in self?.canReceiveFiles == true }) {
            [weak self, drop = drops] selection in
            guard let self else { return }
            // A newer drop took over, so telling the page that nothing arrives would end that one.
            guard let selection else { return drop == drops ? cancelDrop() : () }
            ChromiumEngine.shared.send(ChromiumMessage.drag, page: identifier) {
                $0["kind"] = "drop"
                $0["url"] = url.absoluteString
                $0["x"] = max(0, Double(place.x))
                $0["y"] = max(0, Double(place.y))
                selection.attach(to: &$0)
            }
        }
    }

    /// Whether the original page lifetime can accept a new, explicitly requested download.
    /// - Parameter generation: The lifetime that accepted the original HTTPS GET.
    /// - Returns: Whether that page is still attached and can address its owning space.
    func canRetryDownload(generation: UUID) -> Bool {
        transferGeneration == generation && attached && created && status.failure == nil
            && !status.previewOnly && !status.proxyDecision.isFailClosed && status.downloads != nil
            && downloadRetry == nil && transfers.count < 16
    }

    /// Requests a fresh download using only the original page's one-use native grant.
    /// - Parameters:
    ///   - id: The identifier of the prior native download.
    ///   - source: The validated original address, used for reply validation only.
    ///   - generation: The original page lifetime.
    ///   - receiver: The space's download owner, which must still match this page.
    /// - Returns: Whether the matching fresh download was accepted by the receiver.
    func downloadAgain(id: Int64, source: WebAddress, generation: UUID, into receiver: any TransferReceiver)
        async -> Bool
    {
        guard canRetryDownload(generation: generation), status.downloads === receiver else { return false }
        return await withCheckedContinuation { continuation in
            downloadRetry = DownloadRetry(id: id, source: source, receiver: receiver, continuation: continuation)
            downloadRetryTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard let self, downloadRetry?.id == id else { return }
                ChromiumEngine.shared.send("abandonDownloadAgain", page: identifier) { $0["id"] = id }
                settleDownloadRetry(false)
            }
            ChromiumEngine.shared.send("downloadAgain", page: identifier) { $0["id"] = id }
        }
    }

    /// Releases a forgotten terminal row's native grant before its page closes.
    /// - Parameters:
    ///   - id: The prior native download identifier.
    ///   - generation: The original lifetime that received the download.
    func forgetDownloadAgain(id: Int64, generation: UUID) {
        guard transferGeneration == generation, attached, created else { return }
        ChromiumEngine.shared.send("forgetDownloadAgain", page: identifier) { $0["id"] = id }
    }

    private func settleDownloadRetry(_ accepted: Bool) {
        downloadRetryTimeout?.cancel()
        downloadRetryTimeout = nil
        downloadRetry?.continuation.resume(returning: accepted)
        downloadRetry = nil
    }

    private func download(_ operation: String, _ message: ChromiumEvent) {
        guard let id = message.integer("id", in: 1...Int64(UInt32.max)) else { return }
        switch operation {
        case "progress":
            if let success = message.flag("complete") {
                if generatedDownload?.id == id {
                    generatedDownload?.task.cancel()
                    generatedDownload = nil
                }
                transfers.removeValue(forKey: id)?.end(success: success, again: message.flag("again") == true)
            } else if let transfer = transfers[id] {
                transfer.percent = message.integer("percent", in: 0...100)
                transfer.receivedBytes = message.integer("received", in: 0...Int64.max)
                if let paused = message.flag("paused"), let pausable = message.flag("canPause") {
                    transfer.update(paused: paused, pausable: pausable)
                }
            }
            return
        case "controlRejected":
            transfers[id]?.controlRejected()
            return
        case "retryRejected":
            if downloadRetry?.id == id { settleDownloadRetry(false) }
            return
        default: break
        }
        guard transfers[id] == nil, generatedDownload?.id != id else { return }
        let retry = message.integer("retry", in: 0...Int64(UInt32.max))
        guard let generated = message.flag("generated"), let confirm = message.flag("confirm"),
            let retry, transfers.count < 16, let receiver = status.downloads,
            let url = message.url(), url.scheme == "https", let source = WebAddress(url),
            let name = message.string("name", limit: 512), let mime = message.string("mime", limit: 256),
            !confirm || generated,
            !generated
                || (retry == 0 && url == committed && !status.awaitingSiteCommit
                    && status.finishAuthentication == nil && !status.proxyDecision.isFailClosed),
            retry == 0
                ? status.canAnswerDevice && message.url("document") == committed
                : downloadRetry?.id == retry && downloadRetry?.source == source
                    && downloadRetry?.receiver === receiver && attached && created && status.failure == nil
                    && !status.previewOnly && !status.proxyDecision.isFailClosed
        else {
            ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
            if let retry, downloadRetry?.id == retry { settleDownloadRetry(false) }
            return
        }
        if generated && confirm {
            guard generatedDownload == nil else {
                ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
                return
            }
            let document = status.searchIdentity
            let lifetime = transferGeneration
            let task = Task { [weak self, weak receiver] in
                guard let self, generatedDownload?.id == id else { return }
                guard let receiver, lifetime == transferGeneration, document == status.searchIdentity,
                    committed == url, status.downloads === receiver, !Task.isCancelled
                else {
                    generatedDownload = nil
                    ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
                    return
                }
                let allowed = await status.confirmGeneratedDownload(name: name, mime: mime)
                guard generatedDownload?.id == id else { return }
                generatedDownload = nil
                guard allowed, !Task.isCancelled, attached, created,
                    lifetime == transferGeneration, document == status.searchIdentity, committed == url,
                    status.canAnswerDevice, status.downloads === receiver, !status.proxyDecision.isFailClosed,
                    transfers.count < 16
                else {
                    ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
                    return
                }
                acceptDownload(id, source: source, name: name, mime: mime, retry: 0, generated: true, into: receiver)
            }
            generatedDownload = (id, task)
            return
        }
        acceptDownload(id, source: source, name: name, mime: mime, retry: retry, generated: generated, into: receiver)
    }

    private func acceptDownload(
        _ id: Int64, source: WebAddress, name: String, mime: String, retry: Int64,
        generated: Bool, into receiver: any TransferReceiver
    ) {
        if let proxy = storage?.proxy,
            !proxy.controller.configuration.permits(.downloads, in: proxySpaceID)
        {
            ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
            if retry != 0 { settleDownloadRetry(false) }
            return
        }
        let transfer = ChromiumTransfer(
            source: source, page: identifier, id: id, origin: self, generation: transferGeneration, generated: generated
        )
        transfers[id] = transfer
        receiver.receive(transfer)
        guard transfer.observer != nil else {
            transfers.removeValue(forKey: id)
            ChromiumEngine.shared.send("cancelDownload", page: identifier) { $0["id"] = id }
            if retry != 0 { settleDownloadRetry(false) }
            return
        }
        transfer.begin(name: name, mime: mime)
        if retry != 0 { settleDownloadRetry(true) }
    }

    private func dialog(_ message: ChromiumEvent) {
        let decline: () -> Void = { [identifier] in
            ChromiumEngine.shared.send(ChromiumMessage.dialogReply, page: identifier) { $0["accept"] = false }
        }
        if message.string("kind", limit: 16) == "leave" { return warnBeforeLeaving(message) }
        guard let kindName = message.string("kind", limit: 16),
            let text = message.string("message", limit: ChromiumMessage.text),
            let origin = message.url("site"), origin.scheme == "https", !assistant, let source = WebAddress(origin),
            let site = status.secureSite, DeviceRequest.authority(source) == site, status.canAnswerDevice,
            !status.previewOnly
        else { return decline() }
        let kind: PageQuestion.Kind
        switch kindName {
        case "alert": kind = .alert
        case "confirm": kind = .confirm
        case "prompt":
            kind = .prompt(PageQuestion.clean(message.string("text", limit: ChromiumMessage.text) ?? ""))
        default: return decline()
        }
        dialogOpen = true
        status.panels.ask(site: site, kind: kind, message: text) { [weak self, identifier] answer in
            self?.dialogOpen = false
            ChromiumEngine.shared.send(ChromiumMessage.dialogReply, page: identifier) {
                $0["accept"] = answer != nil
                $0["text"] = answer ?? ""
            }
        }
    }

    private var inKeyWindow: Bool {
        guard let view, !view.isHiddenOrHasHiddenAncestor, !status.passive, !status.previewOnly,
            let content = NSApplication.shared.keyWindow?.contentView
        else { return false }
        return view.isDescendant(of: content)
    }

    /// Asks before discarding work the page says is unsent.
    ///
    /// Leaves at once when nobody can answer.
    private func warnBeforeLeaving(_ message: ChromiumEvent) {
        let reply: (Bool) -> Void = { [identifier] leave in
            ChromiumEngine.shared.send(ChromiumMessage.dialogReply, page: identifier) { $0["accept"] = leave }
        }
        guard let url = message.url("site"), url == committed, let address = WebAddress(url),
            status.failure == nil, inKeyWindow
        else { return reply(true) }
        // Another open question would answer this one with “Stay” and hold the person on the page.
        if status.panels.question != nil { status.panels.cancel() }
        dialogOpen = true
        status.panels.ask(site: address.authority, kind: .leave, message: "") { [weak self] answer in
            reply(answer != nil)
            guard let self else { return }
            dialogOpen = false
            if answer == nil { stay() }
        }
    }

    /// Returns the address and progress to the document that stays on screen.
    private func stay() {
        navigationTask?.cancel()
        navigationTask = nil
        pendingAddress = nil
        loading = false
        status.progress = nil
        status.awaitingSiteCommit = false
    }

    /// Asks for the name and password of the exact server being opened.
    ///
    /// Plume never stores the answer. Chromium keeps it in memory for this session.
    private func signIn(_ message: ChromiumEvent) {
        let decline: () -> Void = { [identifier] in
            ChromiumEngine.shared.send(ChromiumMessage.signIn, page: identifier) { $0["accept"] = false }
        }
        guard let url = message.url("site"), url.scheme == "https", let address = WebAddress(url),
            !assistant, isolatedVisit == nil, status.failure == nil, inKeyWindow
        else { return decline() }
        signingIn = true
        let retry = message.flag("retry") == true
        status.panels.ask(
            site: DeviceRequest.authority(address), kind: .signIn(retry: retry), message: "", clicked: retry
        ) { [weak self, identifier] answer in
            self?.signingIn = false
            guard let login = PageQuestion.login(answer) else { return decline() }
            ChromiumEngine.shared.send(ChromiumMessage.signIn, page: identifier) {
                $0["accept"] = true
                $0["user"] = login.user
                $0["password"] = login.password
            }
        }
    }

    /// Answers a server that asks for a certificate.
    ///
    /// Chromium keeps the answer for that server until the engine quits, a refusal too.
    private func certificate(_ message: ChromiumEvent) {
        guard let id = message.integer("id", in: 1...Int64.max) else { return }
        let answer: (Int?) -> Void = { [identifier] index in
            ChromiumEngine.shared.send(ChromiumMessage.certificate, page: identifier) {
                $0["id"] = id
                if let index { $0["position"] = Int64(index) }
            }
        }
        guard let url = message.url("site"), url.scheme == "https", let address = WebAddress(url), !assistant,
            isolatedVisit == nil, let data = message.values,
            let listed = try? JSONDecoder().decode([[String]].self, from: data), (1...20).contains(listed.count),
            listed.allSatisfy({ $0.count == 2 && $0[1].utf8.count == 44 })
        else { return answer(nil) }
        let offers = listed.map {
            WorkProof.certificate(name: PageQuestion.clean($0[0]), digest: Data(base64Encoded: $0[1]) ?? Data())
        }
        let server = DeviceRequest.authority(address), saved = storage?.work
        let main = message.flag("main") == true
        if main || status.secureSite.map({ saved?.knows($0) == true }) == true,
            let known = offers.firstIndex(where: { saved?.trusts($0, on: server) == true })
        {
            return answer(known)
        }
        guard main, status.failure == nil, inKeyWindow else { return answer(nil) }
        signingIn = true
        status.panels.ask(
            site: server,
            kind: .work(WorkRequest(certificates: offers.compactMap(\.name), remembers: saved != nil)), message: "",
            // Chromium would keep a refusal that only came from the pause between two questions.
            clicked: true
        ) { [weak self] reply in
            self?.signingIn = false
            guard let choice = PageQuestion.work(reply, of: offers.count) else { return answer(nil) }
            if choice.always { saved?.allow(offers[choice.index], on: server) }
            answer(choice.index)
        }
    }

    // MARK: Logins

    private func login(_ message: ChromiumEvent) {
        switch message.string("kind", limit: 16) {
        case "found":
            hasFields = true
            let place = -1e6...1e6
            guard let x = message.number("x", in: place), let y = message.number("y", in: place),
                let width = message.number("width", in: place), let height = message.number("height", in: place),
                let view, showsVerifiedSite(view)
            else { return status.login.hide() }
            let zoom = Double(status.zoom) / 100
            let spot = CGRect(x: x * zoom, y: y * zoom, width: width * zoom, height: height * zoom)
                .applying(view.presentation)
            status.login.offer(
                LoginField(
                    x: spot.minX, y: spot.minY, width: spot.width, height: spot.height,
                    named: message.flag("named") == true, secret: message.flag("secret") == true))
        case "gone":
            hasFields = true
            status.login.hide()
        case "typed":
            guard let name = message.string("name", limit: LoginFile.longest),
                let password = message.string("password", limit: LoginFile.longest),
                let origin = message.string("origin", limit: ChromiumMessage.address)
            else { return }
            status.login.submitted(name: name, password: password, origin: origin)
        case "answer":
            guard let id = message.string("id", limit: ChromiumMessage.identifier) else { return }
            loginAnswers.removeValue(forKey: id)?.resume(returning: message.flag("value"))
        default: break
        }
    }

    /// Looks for a login only in a document where a text field had the focus.
    private func askLogin(_ kind: String) {
        guard hasFields, !assistant, created, committed != nil, !loading || kind == "find" else { return }
        if kind == "collect" {
            guard typedLogin else { return }
            typedLogin = false
        }
        ChromiumEngine.shared.send(ChromiumMessage.login, page: identifier) { $0["kind"] = kind }
    }

    /// Sends one request to the visible document and waits at most two seconds.
    private func requestLogin(_ kind: String, _ add: @escaping (inout XPCDictionary) -> Void) async -> Bool? {
        guard attached, created, committed != nil else { return nil }
        let id = UUID().uuidString
        let limit = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.loginAnswers.removeValue(forKey: id)?.resume(returning: nil)
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { reply in
            loginAnswers[id] = reply
            ChromiumEngine.shared.send(ChromiumMessage.login, page: identifier) {
                $0["kind"] = kind
                $0["id"] = id
                add(&$0)
            }
        }
    }

    /// Answers a passkey call.
    ///
    /// The engine adds the document's address, so the page can't choose its origin.
    private func passkey(_ message: ChromiumEvent) {
        guard let id = message.string("id", limit: ChromiumMessage.identifier),
            let text = message.string("text", limit: PasskeyRequest.largest), let url = message.url(),
            url.scheme == "https", let address = WebAddress(url)
        else { return }
        let origin = "https://" + DeviceRequest.authority(address)
        let clicked = message.flag("clicked") == true
        Task { [weak self, passkeys = status.passkeys, identifier] in
            let answer = await passkeys.answer(text, origin: origin, clicked: clicked)
            guard self?.created == true else { return }
            ChromiumEngine.shared.send(ChromiumMessage.passkey, page: identifier) {
                $0["id"] = id
                $0["text"] = answer
            }
        }
    }

    /// Handles a main document that starts or stops needing the Mac's position.
    ///
    /// The engine names the document and adds its address, so a page can't ask for another site.
    private func location(_ message: ChromiumEvent) {
        guard let id = message.string("id", limit: ChromiumMessage.identifier), !id.isEmpty,
            let needed = message.flag("value"), let precise = message.flag("precise")
        else { return }
        guard needed else { return place.stop(document: id) }
        guard persistent, !assistant, isolatedVisit == nil, let url = message.url(), url.scheme == "https",
            let address = WebAddress(url)
        else { return }
        place.start(document: id, site: DeviceRequest.authority(address), precise: precise)
    }

    private func sendLocation(_ answer: SiteLocation.Answer, to document: String, site: String) {
        guard created else { return }
        ChromiumEngine.shared.send(ChromiumMessage.location, page: identifier) {
            $0["id"] = document
            $0["site"] = "https://" + site
            switch answer {
            case .allowed: $0["kind"] = "allowed"
            case .update(.denied): $0["kind"] = "denied"
            case .update(.unavailable): $0["kind"] = "unavailable"
            case .update(.position(let position)):
                $0["kind"] = "position"
                $0["latitude"] = position.latitude
                $0["longitude"] = position.longitude
                $0["accuracy"] = position.accuracy
                $0["time"] = (position.date.timeIntervalSince1970 * 1000).rounded()
                if let altitude = position.altitude { $0["altitude"] = altitude }
                if let accuracy = position.altitudeAccuracy { $0["altitudeAccuracy"] = accuracy }
                if let heading = position.heading { $0["heading"] = heading }
                if let speed = position.speed { $0["speed"] = speed }
            }
        }
    }

    private func forgetLogins() {
        hasFields = false
        typedLogin = false
        view?.typesSecret = false
        let waiting = loginAnswers.values
        loginAnswers = [:]
        for reply in waiting { reply.resume(returning: nil) }
    }

    private func menu(_ message: ChromiumEvent) {
        let bound = Double(ChromiumMessage.viewPoints)
        guard let x = message.number("x", in: 0...bound),
            let y = message.number("y", in: 0...bound)
        else { return }
        let link = message.url("link").flatMap(WebAddress.init)
        let selection = message.string("selection", limit: ChromiumMessage.text) ?? ""
        showMenu(
            ChromiumMenu(
                point: CGPoint(x: x, y: y), link: link, selection: selection,
                image: TransferPolicy.menuTarget(message.string("image", limit: WebAddress.limit)),
                document: message.url("document"), copiesPicture: message.flag("copies") == true,
                editable: message.flag("editable") == true,
                misspelled: message.string("misspelled", limit: 256).flatMap { $0.isEmpty ? nil : $0 },
                guesses: (message.string("guesses", limit: 1300) ?? "").split(separator: "\n").prefix(5)
                    .map(String.init)
            ))
    }

    private func showMenu(_ item: ChromiumMenu) {
        guard let view, let window = view.host, !view.shielded, !view.isHiddenOrHasHiddenAncestor else { return }
        let menu = makeMenu(item, in: view)
        defer {
            ChromiumMenuAction.release(menu)
        }
        guard !menu.items.isEmpty else { return }
        // The engine answers after the click's own event has passed. AppKit needs one to place a context menu.
        let place = view.convert(item.point.applying(view.presentation), to: nil)
        guard
            let click = NSEvent.mouseEvent(
                with: .rightMouseDown, location: place, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)
        else { return }
        popUp(menu, click, view)
    }

    /// Puts a picture the person just asked for on the clipboard.
    ///
    /// The clipboard keeps its contents when the page changed or the engine had no picture. A beep says so.
    private func copied(_ picture: Data?) {
        guard let copy = copying else { return }
        copying = nil
        guard let picture, picture.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), attached,
            committed == copy.document, .now < copy.deadline
        else { return NSSound.beep() }
        pasteboard.clearContents()
        pasteboard.setData(picture, forType: .png)
    }

    /// Builds the menu for what is under the pointer, in the order Mac apps use.
    ///
    /// - Parameters:
    ///   - item: The engine's bounded description of the click.
    ///   - view: The page that receives the editing commands.
    /// - Returns: A menu whose items retain their actions until the caller clears them.
    func makeMenu(_ item: ChromiumMenu, in view: ChromiumView) -> NSMenu {
        let menu = NSMenu()
        @MainActor func add(_ title: String, enabled: Bool = true, _ run: @escaping () -> Void) {
            let action = ChromiumMenuAction(title, run: run)
            action.item.isEnabled = enabled
            menu.addItem(action.item)
        }
        @MainActor func separate() {
            if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        }
        menu.autoenablesItems = false
        if let word = item.misspelled {
            for guess in item.guesses {
                add(guess) { [weak view] in view?.respell("respell", guess) }
            }
            if item.guesses.isEmpty { add(String(localized: "No Guesses Found"), enabled: false) {} }
            separate()
            // The Mac's shared dictionary would outlive a private window.
            if persistent { add(String(localized: "Learn Spelling")) { [weak view] in view?.respell("learn", word) } }
            separate()
        }
        // A menu can stay open while the page moves on. Its choices belong to the document that was clicked.
        let origin = status.searchIdentity
        if let link = item.link, status.secureSite != nil {
            let open = ChromiumMenuAction(String(localized: "Open Link in New Tab")) { [weak self] in
                guard let self, status.searchIdentity == origin else { return }
                let target = storage?.links.cleans(status.secureSite ?? "") == false ? link : LinkPrivacy.clean(link)
                _ = status.openBackgroundTab?(target)
            }
            menu.addItem(open.item)
            let copy = ChromiumMenuAction(String(localized: "Copy Link")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(LinkPrivacy.clean(link).url.absoluteString, forType: .string)
            }
            menu.addItem(copy.item)
        }
        if let document = item.document, document == committed, status.secureSite != nil, !assistant,
            status.finishAuthentication == nil, status.canAnswerDevice, status.downloads != nil
        {
            let identity = status.searchIdentity
            let revision = storage?.proxy?.revision
            @MainActor func addSave(_ title: String, _ target: WebAddress?) {
                guard let target, storage?.proxy?.allowsDownload(target.url) != false else { return }
                let save = ChromiumMenuAction(title) { [weak self] in
                    guard let self, attached, created, committed == document, status.searchIdentity == identity,
                        status.canAnswerDevice, status.secureSite != nil, status.downloads != nil,
                        !status.proxyDecision.isFailClosed, revision == storage?.proxy?.revision,
                        storage?.proxy?.allowsDownload(target.url) != false
                    else { return }
                    ChromiumEngine.shared.send("saveResource", page: identifier) {
                        $0["url"] = target.url.absoluteString
                        $0["document"] = document.absoluteString
                    }
                }
                menu.addItem(save.item)
            }
            addSave(String(localized: "Save Image"), item.image)
            addSave(String(localized: "Download Linked File"), TransferPolicy.menuTarget(item.link?.url.absoluteString))
        }
        if item.copiesPicture, let document = item.document, document == committed, !assistant, status.failure == nil {
            add(String(localized: "Copy Image")) { [weak self] in
                guard let self, attached, committed == document else { return }
                copying = (document, .now + .seconds(10))
                ChromiumEngine.shared.send(ChromiumMessage.copyImage, page: identifier)
            }
        }
        let phrase = item.selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if !phrase.isEmpty {
            separate()
            let short = phrase.count > 24 ? phrase.prefix(24) + "…" : phrase[...]
            // The Mac may ask Apple about the words, outside Plume’s proxy and after a private window is gone.
            if persistent, storage?.proxy?.controller.configuration.isActive(for: proxySpaceID) != true,
                phrase.count <= 100, !phrase.contains(where: \.isNewline)
            {
                add(String(localized: "Look Up “\(short)”")) { [weak view] in
                    guard let view else { return }
                    view.showDefinition(
                        for: NSAttributedString(string: phrase), at: item.point.applying(view.presentation))
                }
            }
            let providers = SearchProviders.shared
            if let provider = providers.all.first(where: { $0.shortcut == providers.choice }), status.canAnswerDevice,
                let address = provider.search(phrase.split(whereSeparator: \.isWhitespace).joined(separator: " "))
            {
                add(String(localized: "Search with \(provider.name)")) { [weak self] in
                    guard let self, status.searchIdentity == origin, status.openClickedTab?(address) != true
                    else { return }
                    _ = status.openBackgroundTab?(address)
                }
            }
        }
        separate()
        if item.editable {
            add(String(localized: "Cut"), enabled: !item.selection.isEmpty) { [weak view] in view?.cut(nil) }
        }
        if item.editable || !item.selection.isEmpty {
            add(String(localized: "Copy"), enabled: !item.selection.isEmpty) { [weak view] in view?.copy(nil) }
        }
        if item.editable {
            add(String(localized: "Paste")) { [weak view] in view?.paste(nil) }
            add(String(localized: "Paste and Match Style")) { [weak view] in view?.pasteAsPlainText(nil) }
            separate()
            add(String(localized: "Select All")) { [weak view] in view?.selectAll(nil) }
        }
        if menu.items.isEmpty, !assistant, status.failure == nil {
            add(String(localized: "Back"), enabled: status.canGoBack) { [weak self] in self?.perform(.back) }
            add(String(localized: "Forward"), enabled: status.canGoForward) { [weak self] in self?.perform(.forward) }
            add(String(localized: "Reload")) { [weak self] in self?.perform(.reload) }
            if status.onPrintRequest != nil {
                separate()
                add(String(localized: "Print…"), enabled: !loading) { [weak self] in self?.status.onPrintRequest?() }
            }
        }
        separate()
        addExtensionItems(to: menu, for: item)
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        return menu
    }

    private var initialRetry: WebAddress? {
        guard !hasDisplayedPage, isolatedVisit == nil, let url = pendingAddress?.url,
            url.scheme?.lowercased() == "https"
        else { return nil }
        // Drop any one-time HTTP offer. Only the original native GET can be retried.
        return WebAddress(url)
    }

    private func fail(_ reason: PageFailure) {
        guard report != nil else { return }
        startFailure?.cancel()
        startFailure = nil
        endRequests()
        fullScreen?.leave()
        let preservedProxy = reason == .proxyBlocked ? status.proxyDecision : .direct
        navigationTask?.cancel()
        navigationTask = nil
        status.decoration.hue = nil
        if attached { ChromiumEngine.shared.detach(page: identifier) }
        attached = false
        created = false
        view?.clear()
        var stop: PageStop?
        if reason == .terminated {
            stop = PageStop(address: pendingAddress, isRepeated: status.isReopened)
            if case .web(let address, _) = status.location { stop?.address = address }
        }
        status.reset()
        status.proxyDecision = preservedProxy
        if reason != .certificate { status.retryAddress = initialRetry }
        status.failure = reason
        status.stop = stop
        let notify = report
        report = nil
        notify?(false)
    }

    // MARK: Chromium's network errors

    /// Whether a Chromium network error code (`net_error_list.h`) reports a proxy, tunnel, or PAC failure.
    ///
    /// - Parameter code: The negative error number.
    /// - Returns: True when the error originated from proxy routing or mandatory PAC enforcement.
    static func isProxyError(_ code: Int64) -> Bool {
        switch code {
        case -111, -115, -120, -121, -127, -130, -131, -136, -170, -186, -187, -188, -323, -327, -364, -366, -367:
            true
        default:
            false
        }
    }

    /// Classifies a Chromium network error code (`net_error_list.h`) as a Plume failure.
    ///
    /// - Parameter code: The negative error number.
    /// - Returns: A failure to show, or nil for a cancelled load.
    static func reason(_ code: Int64) -> PageFailure? {
        if isProxyError(code) { return .proxyBlocked }
        return switch code {
        case -3: nil
        case -106, -21: .offline
        case -105, -137, -102, -104, -109, -118, -7, -15, -100, -101: .unreachable
        case -299 ... -200, -107, -113, -110, -150, -117, -123, -125, -126, -129, -134, -141, -153: .certificate
        default: .unavailable
        }
    }

    /// Whether an HTTPS failure leaves room to offer the plain HTTP address: a refused or timed-out
    /// connection, never a certificate problem.
    ///
    /// - Parameter code: The failed HTTPS attempt's error number.
    /// - Returns: True only for a refused connection or timeout.
    static func permitsHTTP(_ code: Int64) -> Bool {
        code == -102 || code == -118 || code == -7
    }

    /// Names a certificate problem in Plume's words.
    ///
    /// - Parameter code: The error number.
    /// - Returns: The known cause, or nil.
    static func connection(_ code: Int64) -> ConnectionFailure? {
        switch code {
        case -201: .date
        case -202: .issuer
        case -200, -203, -205, -206, -207, -208, -210, -211, -212, -213: .untrusted
        case -110, -117, -123: .client
        case -107, -113, -125, -126, -129, -134, -141, -153: .transport
        default: nil
        }
    }
}
