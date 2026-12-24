import WebKit

/// A WebKit group offered for explicit removal alongside one site’s history.
struct WebsiteRemoval {
    /// The exact group label the user must see before choosing removal.
    let domain: String
    /// Whether this group includes cookies.
    var cookies = false
    /// Whether this group includes data beyond cookies.
    var otherStorage = false
    /// Deletes only the displayed records in the owning store.
    let remove: () async throws -> Void

    /// Checks a label against the requested host on a DNS boundary.
    ///
    /// - Parameters:
    ///   - host: The ASCII host without its port.
    ///   - domain: The group reported by the engine.
    /// - Returns: Whether this group can be offered for this host.
    static func matches(host: String, domain: String) -> Bool {
        guard !domain.isEmpty, domain.utf8.count <= 253 else { return false }
        if host == domain { return true }
        return domain.contains(".") && host.hasSuffix("." + domain)
            && !host.allSatisfy { $0.isNumber || $0 == "." }
    }
}

/// One website data boundary shared by the pages of a space.
protocol WebsiteStorage: AnyObject {
    /// Creates a page that uses this space's data when opened.
    ///
    /// - Parameter restoration: The destination and state of a tab from this space.
    /// - Returns: An unopened engine.
    func page(restoring restoration: PageRestoration) -> any PageEngine

    /// Looks up a removable group without clearing any data.
    ///
    /// - Parameter address: The site shown in the confirmation.
    /// - Returns: A scoped group or nil when no data matches.
    func removal(for address: WebAddress) async -> WebsiteRemoval?

    /// Retires this store after its pages have been released.
    ///
    /// - Throws: An error if pages are still live or WebKit cannot remove the data.
    func remove() async throws
}

/// A lazily opened WebKit profile or a single in-memory session.
final class WebKitStorage: WebsiteStorage {
    /// A store cannot be removed while one of its views or another removal is active.
    enum Failure: Error {
        /// Release all pages and wait for any pending removal before trying again.
        case inUse
        /// WebKit could not confirm both data stores were emptied.
        case incomplete
        /// The separate Chromium process could not yet confirm profile deletion.
        case chromiumPending
        /// A provider retained data or could not verify its size.
        case providerDataRemaining
    }

    /// The ordinary storage actor that authenticates this profile’s extension approvals.
    var approvalStorage: LocalStorage?

    /// Live proxy bridge applying fail-closed `proxyConfigurations` and subresource rules to this store.
    var proxy: WebKitProxyBridge? {
        didSet {
            proxy?.observeUpdates(
                pages: { [weak self] in
                    guard let self else { return 0 }
                    return chromiumPages.allObjects.count { $0.live }
                        + views.allObjects.count { ($0.navigationDelegate as? WebKitPage)?.live == true }
                },
                { [weak self] in self?.reapplyProxy() })
            route = proxy.map { ($0.controller.closed, $0.chromiumPolicy.rules) }
            if let data { proxy?.apply(to: data) }
        }
    }

    /// The rules that open connections started under.
    ///
    /// Chromium’s version describes the whole route for both engines.
    private var route: (closed: Bool, rules: ChromiumProxyConfig)?

    /// Reapplies updated proxy rules immediately to the active data store and every live view.
    ///
    /// Pages that may be using another route end first. Nothing was open while the kill switch was on.
    func reapplyProxy() {
        guard !retired, !removing, !purged, let proxy else { return }
        if let store = data {
            proxy.apply(to: store)
        }
        let rules = proxy.chromiumPolicy.rules
        let moved = proxy.controller.closed || route.map { !$0.closed && $0.rules != rules } ?? true
        route = (proxy.controller.closed, rules)
        if moved { existingExtensions?.routeChanged() }
        for view in views.allObjects {
            if moved, let page = view.navigationDelegate as? WebKitPage {
                page.proxyRulesChanged()
                continue
            }
            if proxy.restrictPeers {
                view.stopLoading()
                if let page = view.navigationDelegate as? WebKitPage { page.stopProtectedCall() }
                view.setCameraCaptureState(.none, completionHandler: nil)
                view.setMicrophoneCaptureState(.none, completionHandler: nil)
                if !PrivateWebKit.live.disablePeerConnections(on: view.configuration.preferences).isApplied {
                    view.loadHTMLString("", baseURL: nil)
                    continue
                }
            }
            Task { @MainActor [weak view] in
                guard let view else { return }
                let revision = proxy.revision
                if !(await proxy.syncSubresourceRules(on: view)), revision == proxy.revision {
                    view.stopLoading()
                    view.loadHTMLString("", baseURL: nil)
                }
            }
        }
        updateChromium(proxy)
    }

    /// Brings the Chromium profile and its pages in line with new rules.
    ///
    /// The profile outlives its pages, because extensions keep working in it.
    private func updateChromium(_ proxy: WebKitProxyBridge) {
        let engine = ChromiumEngine.shared
        let previous = chromiumRules?.run == engine.generation ? chromiumRules?.policy : nil
        let policy = proxy.chromiumPolicy
        if let previous, previous != policy { prepareChromium(chromiumContext) }
        for page in chromiumPages.allObjects { page.proxyRulesChanged() }
        guard engine.running else { return }
        if proxy.controller.closed {
            proxy.controller.confirm { await engine.stop() }
        } else if let previous, previous.rules != policy.rules {
            proxy.controller.confirm { [chromiumContext] in await engine.replace(policy, in: chromiumContext) }
        }
    }

    /// The profile that this space or session owns in the Chromium engine.
    var chromiumContext: ChromiumContext {
        ChromiumContext(space: identifier?.uuidString ?? chromiumSession ?? "", memory: identifier == nil)
    }

    /// The rules that this space’s Chromium pages must follow now.
    var chromiumPolicy: ChromiumPolicy { proxy?.chromiumPolicy ?? .empty }

    /// Sends the current rules before a page in the profile can open anything.
    ///
    /// - Parameters:
    ///   - context: The page’s profile. An isolated visit has its own.
    ///   - always: Whether the profile may be new, so an earlier message doesn’t count.
    func prepareChromium(_ context: ChromiumContext, always: Bool = false) {
        let engine = ChromiumEngine.shared
        let policy = chromiumPolicy
        if context == chromiumContext {
            if !always, let sent = chromiumRules, sent.run == engine.generation, sent.policy == policy { return }
            chromiumRules = (engine.generation, policy)
        }
        engine.send(policy, to: context)
    }

    /// The existing controller, without opening website storage on an empty start page.
    private(set) var existingExtensions: ExtensionHost?

    /// Opens the space's extension controller on demand, never for temporary browsing.
    var extensions: ExtensionHost? {
        guard let identifier, !retired, !removing, !purged else { return nil }
        if let existingExtensions { return existingExtensions }
        let store = openStore()
        let host = ExtensionHost(profile: identifier, store: store, approvals: approvalStorage)
        existingExtensions = host
        return host
    }

    /// Opens this space's data with its proxy rules in place, because even clearing data can start WebKit's network.
    private func openStore() -> WKWebsiteDataStore {
        let store = data ?? identifier.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent()
        if data !== store { proxy?.apply(to: store) }
        data = store
        return store
    }

    /// The icon collection is unavailable during removal.
    ///
    /// Old requests can only reach the retired collection.
    var siteIcons: SiteIcon? { removing || retired || purged ? nil : icons }
    private var icons = SiteIcon()

    /// Temporary exceptions for outgoing link cleaning.
    let links = LinkSettings()
    /// Extra WebKit privacy choices scoped to this store.
    let protection = ProtectionPolicy()

    /// Layout preferences shared by views of this space.
    let zoom: SiteZoom
    /// Which engine draws this space's pages, by default and per site.
    let engines: EngineChoice
    /// Logins saved in this space, absent in private windows.
    let logins: LoginVault?
    /// Sites that may use a work account or a certificate, absent in private windows.
    let work: WorkSignIns?
    /// The memory-only Chromium profile shared by a private session's pages.
    let chromiumSession: String?
    /// Page color choices independent of other spaces.
    let colors: SiteColors
    private let identifier: UUID?
    private let views = NSHashTable<WKWebView>.weakObjects()
    private let chromiumPages = NSHashTable<ChromiumPage>.weakObjects()
    private var chromiumRules: (run: UUID, policy: ChromiumPolicy)?
    private var removing = false
    private var retired = false
    private var purged = false
    private var data: WKWebsiteDataStore?

    /// Creates an unopened profile for a validated space identifier.
    ///
    /// - Parameter identifier: A nonzero profile identifier. WebKit raises an exception for zero.
    init?(identifier: UUID) {
        guard identifier.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        self.identifier = identifier
        #if DEBUG
            zoom = SiteZoom()
            colors = SiteColors()
            work = WorkSignIns(space: identifier, defaults: nil)
            engines = EngineChoice(space: identifier, defaults: Self.debugEngineDefaults)
            logins = LoginVault.shared(identifier) {
                LoginFile(space: identifier, directory: nil, cipher: nil, keys: Self.debugLoginKeys)
            }
        #else
            zoom = SiteZoom(space: identifier, defaults: .standard)
            colors = SiteColors(id: identifier, defaults: .standard)
            work = WorkSignIns(space: identifier, defaults: .standard)
            engines = EngineChoice(space: identifier, defaults: .standard)
            logins = LoginVault.shared(identifier) {
                LoginFile(
                    space: identifier, directory: LoginVault.directory, cipher: ProtectedPreference.cipher,
                    keys: EnclaveLoginKeys())
            }
        #endif
        chromiumSession = nil
    }

    #if DEBUG
        /// Debug keeps engine choices for its own spaces, apart from the installed browser's.
        private static var debugEngineDefaults: UserDefaults? {
            CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest") }) ? nil : .standard
        }

        /// Debug keeps logins in memory.
        ///
        /// Tests use a software key, so no system panel opens.
        private static var debugLoginKeys: any LoginKeys {
            let testing =
                CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest") })
                || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            return testing ? FakeLoginKeys() : EnclaveLoginKeys()
        }
    #endif

    /// Creates a distinct session that can only use memory.
    /// - Parameter preview: An ordinary Debug identity for routing, never a persistent store.
    init(preview: UUID? = nil) {
        identifier = nil
        zoom = SiteZoom()
        colors = SiteColors()
        engines = EngineChoice(space: preview)
        work = nil
        #if DEBUG
            logins = preview.map {
                LoginVault(file: LoginFile(space: $0, directory: nil, cipher: nil, keys: Self.debugLoginKeys))
            }
        #else
            logins = nil
        #endif
        chromiumSession = UUID().uuidString
    }

    /// Registers an open Chromium page so the space can't be removed under it.
    ///
    /// - Parameter page: The page being opened.
    /// - Returns: False once removal has begun.
    func opened(_ page: ChromiumPage) -> Bool {
        guard !retired, !removing, !purged else { return false }
        chromiumPages.add(page)
        return true
    }

    /// Forgets a closed Chromium page.
    ///
    /// - Parameter page: The page that closed.
    func closed(_ page: ChromiumPage) {
        chromiumPages.remove(page)
    }

    func page(restoring restoration: PageRestoration) -> any PageEngine {
        let kind = restoration.engine ?? engines.engine(for: restoration.address)
        guard restoration.httpVisit == nil, restoration.address?.url.scheme == "https",
            kind == .chromium, engines.available, !retired, !removing, !purged
        else {
            return WebKitPage(storage: self, restoration: restoration)
        }
        return ChromiumPage(storage: self, space: identifier, restoration: restoration)
    }

    func removal(for address: WebAddress) async -> WebsiteRemoval? {
        guard !retired, !removing, !purged, let host = address.url.host()?.lowercased() else { return nil }
        let store = openStore()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        guard !Task.isCancelled, !removing, data === store,
            let domain = records.map({ $0.displayName.lowercased() })
                .filter({ WebsiteRemoval.matches(host: host, domain: $0) })
                .max(by: { $0.count < $1.count })
        else { return nil }
        let selected = records.filter { $0.displayName.lowercased() == domain }
        let kinds = selected.reduce(into: Set<String>()) { $0.formUnion($1.dataTypes) }
        return WebsiteRemoval(
            domain: domain, cookies: kinds.contains(WKWebsiteDataTypeCookies),
            otherStorage: !kinds.subtracting([WKWebsiteDataTypeCookies]).isEmpty
        ) { [weak self, weak store] in
            guard let self, let store, data === store, !retired, !removing, !purged else { throw Failure.inUse }
            let host = extensions
            try host?.beginClearing()
            removing = true
            defer { removing = false; host?.endClearing() }
            icons = SiteIcon()
            await store.removeData(ofTypes: types, for: selected)
            let remaining = await store.dataRecords(ofTypes: types)
            guard !remaining.contains(where: { $0.displayName.lowercased() == domain }) else { throw Failure.inUse }
        }
    }

    /// Forgets what the person chose for one site, apart from its stored data.
    ///
    /// - Parameter site: The verified HTTPS authority.
    /// - Returns: False when a saved choice is still there.
    func forgetChoices(for site: String) -> Bool {
        colors.set(site, adapt: true)
        if !links.cleans(site) { links.toggle(site) }
        protection.reset(site)
        return work?.forget(site) ?? true
    }

    /// Creates a view with this session's store assigned before initialization.
    ///
    /// - Parameters:
    ///   - configuration: The caller's navigation and security settings.
    ///   - window: An ordinary browser window, absent for sign-in and private pages.
    ///   - pageColors: Preferences prepared before constructing the view.
    /// - Returns: A registered view, or nil once removal has begun.
    func makeView(configuration: WKWebViewConfiguration, window: UUID? = nil, pageColors: PageColors? = nil)
        -> WKWebView?
    {
        guard !retired, !removing, !purged else { return nil }
        let store = openStore()
        if proxy?.restrictPeers == true,
            !PrivateWebKit.live.disablePeerConnections(on: configuration.preferences).isApplied
        {
            return nil
        }
        configuration.websiteDataStore = store
        if window != nil { configuration.webExtensionController = extensions?.controller }
        let view = DocumentSurface(frame: .zero, configuration: configuration)
        view.pageColors = pageColors
        pageColors?.changed(view.effectiveAppearance)
        views.add(view)
        if let window { extensions?.windows.opened(view, in: window) }
        return view
    }

    /// Clears this space's site and provider data while retaining its identity.
    ///
    /// - Throws: An error if either store remains nonempty or a competing operation is active.
    func clearBrowsingData() async throws {
        guard !retired, !removing, !purged else { throw Failure.inUse }
        let host = extensions
        try host?.beginClearing()
        removing = true
        defer { removing = false; host?.endClearing() }
        icons = SiteIcon()
        links.clear()
        protection.clear()
        let store = openStore()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let providersCleared = await host?.eraseProviderData() ?? (identifier == nil)
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        let remaining = await store.dataRecords(ofTypes: types)
        guard providersCleared else { throw Failure.providerDataRemaining }
        guard remaining.isEmpty else { throw Failure.incomplete }
    }

    func remove() async throws {
        guard !retired else { return }
        guard !removing, views.allObjects.isEmpty, chromiumPages.allObjects.isEmpty else { throw Failure.inUse }
        if !purged { try await clearBrowsingData() }
        removing = true
        defer { removing = false }
        // On macOS 27.3, deletion alone left cookies on immediate reuse. Retest without
        // this purge when the two-space test finds an empty jar on all supported systems.
        if !purged {
            if identifier != nil, ChromiumEngine.installed {
                guard !engines.resetting else { throw Failure.inUse }
                await engines.resetProfile()
                guard !engines.resetPending else { throw Failure.chromiumPending }
            }
            existingExtensions = nil
            zoom.clear()
            colors.erase()
            work?.erase()
            engines.clear()
            if let logins, await !logins.erase() { throw Failure.incomplete }
            data = nil
            purged = true
        }
        if let identifier {
            // On macOS 27.3 the network process can still hold the cleared store.
            // Drop retries when repeated first attempts succeed across supported systems.
            for delay in [20, 80, 320] {
                do {
                    try await WKWebsiteDataStore.remove(forIdentifier: identifier)
                    retired = true
                    return
                } catch {
                    try await Task.sleep(for: .milliseconds(delay))
                }
            }
            try await WKWebsiteDataStore.remove(forIdentifier: identifier)
        }
        retired = true
    }
}

/// A document that can defer accessible reading to a native decision.
protocol ShieldedPage: NSView {
    /// The native command owner for trackpad gestures.
    var gestureOwner: PageNavigation? { get set }
    /// Whether to exclude the page’s children from assistive navigation.
    var shielded: Bool { get set }
    /// The left edge of the layout viewport inside the document view.
    var leadingInset: CGFloat { get set }
    /// Whether the document takes the keyboard back once the native decision is gone.
    var resumesInput: Bool { get set }
}

extension ShieldedPage {
    /// Returns the keyboard to the document after a native question or permission sheet.
    ///
    /// Keep keyboard focus in a text field or another tab if the user has moved there.
    func resumeInput() {
        if shielded { resumesInput = true; return }
        resumesInput = false
        guard let host = unsafe window, host.isKeyWindow, !isHiddenOrHasHiddenAncestor,
            gestureOwner?.canAnswerDevice == true, !(host.firstResponder is NSTextView), host.attachedSheet == nil
        else { return }
        host.makeFirstResponder(self)
    }

    /// Gives the document the keyboard when nothing else in its window has it.
    ///
    /// A field, a button or the tab list keeps the keyboard. A covered document refuses it.
    func takeFreeInput() {
        guard !shielded, let host = unsafe window, host.firstResponder === host, host.attachedSheet == nil,
            !isHiddenOrHasHiddenAncestor
        else { return }
        host.makeFirstResponder(self)
    }
}

/// Reports the web view’s live children again as soon as the native question is gone.
private final class DocumentSurface: WKWebView, ShieldedPage {
    var pageColors: PageColors?
    weak var gestureOwner: PageNavigation?
    private let pinch = PagePinchSession()
    private var pendingBegin: NSEvent?
    private var zooming = false

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard !shielded, let host = event.window, host.isKeyWindow, let actions = gestureOwner?.takeLinkAction?()
        else { return }
        @MainActor func insert(_ title: String, _ action: (() -> Void)?, replacing identifier: String? = nil) {
            guard let action else { return }
            let item = NSMenuItem(title: title, action: #selector(openLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            if let identifier, let previous = menu.items.first(where: { $0.identifier?.rawValue == identifier }) {
                menu.removeItem(previous)
            }
            menu.insertItem(item, at: 0)
        }
        insert(
            String(localized: "Download Linked File"), actions.link,
            replacing: PrivateWebKit.downloadMenuIdentifier(image: false))
        insert(
            String(localized: "Save Image"), actions.image,
            replacing: PrivateWebKit.downloadMenuIdentifier(image: true))
        insert(String(localized: "Open Link in New Tab"), actions.open)
    }

    @objc private func openLink(_ sender: NSMenuItem) {
        let action = sender.representedObject as? () -> Void
        sender.representedObject = nil
        if !shielded { action?() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        cancelPinch()
        super.viewWillMove(toWindow: newWindow)
    }

    private func cancelPinch() {
        pinch.cancel()
        pendingBegin = nil
        zooming = false
    }

    override func magnify(with event: NSEvent) {
        guard let host = event.window, host.isKeyWindow, unsafe window === host, !isHiddenOrHasHiddenAncestor,
            !shielded, gestureOwner?.exitWebsite == nil, event.magnification.isFinite
        else {
            cancelPinch()
            return
        }
        let phase = event.phase
        if phase.contains(.began) {
            zooming = false
            pendingBegin = event.magnification == 0 ? event : nil
        }
        defer {
            if !phase.isDisjoint(with: [.ended, .cancelled]) {
                pendingBegin = nil
                zooming = false
            }
        }
        // WebKit needs the original event stream, including the first pointer location,
        // to anchor its compositor zoom in a scrolled view with obscured content insets.
        if !zooming {
            guard pinch.update(event.magnification, phase: phase, in: self, scale: magnification) != nil else { return }
            zooming = true
            if let first = pendingBegin {
                pendingBegin = nil
                super.magnify(with: first)
            }
        }
        super.magnify(with: event)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        pageColors?.changed(effectiveAppearance)
    }

    var resumesInput = false
    var shielded = false {
        didSet {
            if shielded, !oldValue {
                // Typing meant for the question must never reach the page behind it.
                if let window = unsafe window, let holder = window.firstResponder as? NSView,
                    holder.isDescendant(of: self)
                {
                    window.makeFirstResponder(nil)
                }
            } else if !shielded, resumesInput {
                resumeInput()
            }
        }
    }

    // A late page autofocus must not take input back from a native prompt or command bar.
    override var acceptsFirstResponder: Bool { !shielded && super.acceptsFirstResponder }

    override func becomeFirstResponder() -> Bool {
        !shielded && super.becomeFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard BrowserKeys.reserved(event, loading: gestureOwner?.isLoading == true) else {
            return super.performKeyEquivalent(with: event)
        }
        // A dimmed browser command must not fall through to the document.
        _ = NSApplication.shared.mainMenu?.performKeyEquivalent(with: event)
        return true
    }

    var leadingInset: CGFloat {
        get { obscuredContentInsets.left }
        set {
            guard newValue != obscuredContentInsets.left else { return }
            obscuredContentInsets.left = newValue
        }
    }

    override func isAccessibilityElement() -> Bool {
        !shielded && super.isAccessibilityElement()
    }

    override func accessibilityChildren() -> [Any]? {
        shielded ? [] : super.accessibilityChildren()
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        shielded ? [] : super.accessibilityChildrenInNavigationOrder()
    }

    override func accessibilityVisibleChildren() -> [Any]? {
        shielded ? [] : super.accessibilityVisibleChildren()
    }
}
