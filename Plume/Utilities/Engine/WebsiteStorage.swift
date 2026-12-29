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

    #if os(macOS)
        /// The ordinary storage actor that authenticates this profile’s extension approvals.
        var approvalStorage: LocalStorage?
    #endif

    /// Live proxy bridge applying fail-closed `proxyConfigurations` and subresource rules to this store.
    var proxy: WebKitProxyBridge? {
        didSet {
            proxy?.observeUpdates(
                pages: { [weak self] in
                    guard let self else { return 0 }
                    let shown = views.allObjects.count { ($0.navigationDelegate as? WebKitPage)?.live == true }
                    #if PLUME_STORE
                        return shown
                    #else
                        return chromiumPages.allObjects.count { $0.live } + shown
                    #endif
                },
                { [weak self] in self?.reapplyProxy() })
            route = proxy.map { ($0.controller.closed, $0.route) }
            if let data { proxy?.apply(to: data) }
        }
    }

    /// The rules that open connections started under.
    #if PLUME_STORE
        private var route: (closed: Bool, rules: UInt64)?
    #else
        private var route: (closed: Bool, rules: ChromiumProxyConfig)?
    #endif

    /// Reapplies updated proxy rules immediately to the active data store and every live view.
    ///
    /// Pages that may be using another route end first. Nothing was open while the kill switch was on.
    func reapplyProxy() {
        guard !retired, !removing, !purged, let proxy else { return }
        if let store = data {
            proxy.apply(to: store)
        }
        let rules = proxy.route
        let moved = proxy.controller.closed || route.map { !$0.closed && $0.rules != rules } ?? true
        route = (proxy.controller.closed, rules)
        #if os(macOS)
            if moved { existingExtensions?.routeChanged() }
        #endif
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
        #if !PLUME_STORE
            updateChromium(proxy)
        #endif
    }

    #if !PLUME_STORE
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
    #endif

    #if os(macOS)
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
    #endif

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
    /// Whether this is a space of its own, not a private window or a preview.
    let ordinary: Bool
    #if !PLUME_STORE
        /// Which engine draws this space's pages, by default and per site.
        let engines: EngineChoice
        /// The memory-only Chromium profile shared by a private session's pages.
        let chromiumSession: String?
    #endif
    #if os(macOS)
        /// Logins saved in this space, absent in private windows.
        let logins: LoginVault?
        /// Sites that may use a work account or a certificate, absent in private windows.
        let work: WorkSignIns?
    #endif
    #if !PLUME_STORE
        /// Page color choices independent of other spaces.
        let colors: SiteColors
    #endif
    private let identifier: UUID?
    private let views = NSHashTable<WKWebView>.weakObjects()
    #if !PLUME_STORE
        private let chromiumPages = NSHashTable<ChromiumPage>.weakObjects()
        private var chromiumRules: (run: UUID, policy: ChromiumPolicy)?
    #endif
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
        ordinary = true
        #if DEBUG
            zoom = SiteZoom()
            #if !PLUME_STORE
                colors = SiteColors()
            #endif
        #else
            zoom = SiteZoom(space: identifier, defaults: .standard)
            #if !PLUME_STORE
                colors = SiteColors(id: identifier, defaults: .standard)
            #endif
        #endif
        #if !PLUME_STORE
            #if DEBUG
                engines = EngineChoice(space: identifier, defaults: Self.debugEngineDefaults)
            #else
                engines = EngineChoice(space: identifier, defaults: .standard)
            #endif
            chromiumSession = nil
        #endif
        #if os(macOS)
            #if DEBUG
                work = WorkSignIns(space: identifier, defaults: nil)
                logins = LoginVault.shared(identifier) {
                    LoginFile(space: identifier, directory: nil, cipher: nil, keys: Self.debugLoginKeys)
                }
            #else
                work = WorkSignIns(space: identifier, defaults: .standard)
                logins = LoginVault.shared(identifier) {
                    LoginFile(
                        space: identifier, directory: LoginVault.directory, cipher: ProtectedPreference.cipher,
                        keys: EnclaveLoginKeys())
                }
            #endif
        #endif
    }

    #if DEBUG && !PLUME_STORE
        /// Debug keeps engine choices for its own spaces, apart from the installed browser's.
        private static var debugEngineDefaults: UserDefaults? {
            CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest") }) ? nil : .standard
        }
    #endif

    #if DEBUG && os(macOS)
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
        #if !PLUME_STORE
            colors = SiteColors()
        #endif
        ordinary = preview != nil
        #if !PLUME_STORE
            engines = EngineChoice(space: preview)
            chromiumSession = UUID().uuidString
        #endif
        #if os(macOS)
            work = nil
            #if DEBUG
                logins = preview.map {
                    LoginVault(file: LoginFile(space: $0, directory: nil, cipher: nil, keys: Self.debugLoginKeys))
                }
            #else
                logins = nil
            #endif
        #endif
    }

    #if !PLUME_STORE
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
    #endif

    func page(restoring restoration: PageRestoration) -> any PageEngine {
        #if PLUME_STORE
            return WebKitPage(storage: self, restoration: restoration)
        #else
            let kind = restoration.engine ?? engines.engine(for: restoration.address)
            guard restoration.httpVisit == nil, restoration.address?.url.scheme == "https",
                kind == .chromium, engines.available, !retired, !removing, !purged
            else {
                return WebKitPage(storage: self, restoration: restoration)
            }
            return ChromiumPage(storage: self, space: identifier, restoration: restoration)
        #endif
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
            #if os(macOS)
                let host = extensions
                try host?.beginClearing()
                defer { host?.endClearing() }
            #endif
            removing = true
            defer { removing = false }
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
        // The number is saved for the site, so the page on screen doesn’t matter.
        var isForgotten = zoom.set(100, for: site)
        #if !PLUME_STORE
            isForgotten = colors.set(site, adapt: true) && isForgotten
        #endif
        if !links.cleans(site) { links.toggle(site) }
        protection.reset(site)
        #if os(macOS)
            isForgotten = work?.forget(site) != false && isForgotten
        #endif
        return isForgotten
    }

    /// Creates a view with this session's store assigned before initialization.
    ///
    /// - Parameters:
    ///   - configuration: The caller's navigation and security settings.
    ///   - window: An ordinary browser window, absent for sign-in and private pages.
    /// - Returns: A registered view, or nil once removal has begun.
    func makeView(configuration: WKWebViewConfiguration, window: UUID? = nil) -> WKWebView? {
        guard !retired, !removing, !purged else { return nil }
        let store = openStore()
        if proxy?.restrictPeers == true,
            !PrivateWebKit.live.disablePeerConnections(on: configuration.preferences).isApplied
        {
            return nil
        }
        configuration.websiteDataStore = store
        #if os(macOS)
            if window != nil { configuration.webExtensionController = extensions?.controller }
        #endif
        let view = DocumentSurface(frame: .zero, configuration: configuration)
        views.add(view)
        #if os(macOS)
            if let window { extensions?.windows.opened(view, in: window) }
        #endif
        return view
    }

    /// Clears this space's site and provider data while retaining its identity.
    ///
    /// - Throws: An error if either store remains nonempty or a competing operation is active.
    func clearBrowsingData() async throws {
        guard !retired, !removing, !purged else { throw Failure.inUse }
        #if os(macOS)
            let host = extensions
            try host?.beginClearing()
            defer { host?.endClearing() }
        #endif
        removing = true
        defer { removing = false }
        icons = SiteIcon()
        links.clear()
        protection.clear()
        let store = openStore()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        #if os(macOS)
            let providersCleared = await host?.eraseProviderData() ?? (identifier == nil)
        #endif
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        let remaining = await store.dataRecords(ofTypes: types)
        #if os(macOS)
            guard providersCleared else { throw Failure.providerDataRemaining }
        #endif
        guard remaining.isEmpty else { throw Failure.incomplete }
    }

    func remove() async throws {
        guard !retired else { return }
        #if os(iOS)
            // UIKit lets go of a closed page a moment later than the Mac does.
            let limit = ContinuousClock.now + .seconds(2)
            while !removing, !views.allObjects.isEmpty, .now < limit { try await Task.sleep(for: .milliseconds(20)) }
            guard !retired else { return }
        #endif
        guard !removing, views.allObjects.isEmpty else { throw Failure.inUse }
        #if !PLUME_STORE
            guard chromiumPages.allObjects.isEmpty else { throw Failure.inUse }
        #endif
        if !purged { try await clearBrowsingData() }
        removing = true
        defer { removing = false }
        // On macOS 27.3, deletion alone left cookies on immediate reuse. Retest without
        // this purge when the two-space test finds an empty jar on all supported systems.
        if !purged {
            #if !PLUME_STORE
                if identifier != nil, ChromiumEngine.installed {
                    guard !engines.resetting else { throw Failure.inUse }
                    await engines.resetProfile()
                    guard !engines.resetPending else { throw Failure.chromiumPending }
                }
            #endif
            #if os(macOS)
                existingExtensions = nil
            #endif
            zoom.clear()
            #if !PLUME_STORE
                colors.erase()
            #endif
            #if !PLUME_STORE
                engines.clear()
            #endif
            #if os(macOS)
                work?.erase()
                if let logins, await !logins.erase() { throw Failure.incomplete }
            #endif
            data = nil
            purged = true
        }
        if let identifier {
            // On macOS 27.3 the network process can still hold the cleared store.
            // A busy iPhone or iPad needed more than half a second, so the last waits are longer.
            // Drop retries when repeated first attempts succeed across supported systems.
            for delay in [20, 80, 320, 800, 1600] {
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
protocol ShieldedPage: PlatformView {
    /// The native command owner for trackpad gestures.
    var gestureOwner: PageNavigation? { get set }
    /// Whether to exclude the page’s children from assistive navigation.
    var shielded: Bool { get set }
    #if os(macOS)
        /// The left edge of the layout viewport inside the document view.
        var leadingInset: CGFloat { get set }
    #endif
    /// Whether the document takes the keyboard back once the native decision is gone.
    var resumesInput: Bool { get set }
}
