import CryptoKit
import Foundation
import Network
import WebKit

/// Connects a space's ``ProxyController`` to WebKit's `WKWebsiteDataStore.proxyConfigurations`
/// and pre-network `WKContentRuleList` subresource kill switch.
///
/// This bridge is the only proxy component that imports `WebKit`. Every forced proxy configuration
/// is applied with `allowFailover = false` before any navigation is allowed to start.
final class WebKitProxyBridge {
    /// Result of preparing a `WKWebView` and its `WKWebsiteDataStore` for a navigation target.
    enum NavigationPreparation: Equatable {
        /// The navigation may proceed under the evaluated routing decision.
        case allow(ProxyDecision)
        /// The navigation must be cancelled locally so no traffic leaves the device.
        case block(ProxyDecision)
    }

    /// Shared proxy controller observed for live rule updates.
    let controller: ProxyController
    /// Owning ordinary space identifier, or `nil` for private, preview, sign-in, or local HTML sessions.
    let spaceID: UUID?

    /// Local project decisions are present only for an ordinary space.
    var htmlPermissions: HTMLPermissions?

    private var promotedHosts: [UUID: Set<String>] = [:]
    private var directHosts: Set<String> = []
    private var chromium: (revision: UInt64, policy: ChromiumPolicy)?
    /// The last rule list, kept because every navigation needs it and only a new rule or host changes it.
    private var blockList: (revision: UInt64, json: String?, digest: String)?
    private let configuredStores = NSHashTable<WKWebsiteDataStore>.weakObjects()
    private var configuredRevision: UInt64?
    private var compiledRules: [String: WKContentRuleList] = [:]
    private var activeRuleLists: [ObjectIdentifier: WKContentRuleList] = [:]
    private var observerToken: UUID?
    private var onUpdate: (() -> Void)?

    /// Optional reachability verifier invoked before allowing a forced proxy navigation.
    ///
    /// Defaults to a live TCP check against the proxy server only (never contacts destination hosts).
    /// Tests can override this to exercise both reachable and unreachable proxies offline.
    var checkProxyReachability: (@Sendable (ProxyEndpoint) async -> Bool)?

    /// Creates a WebKit proxy bridge bound to one space (or isolated session) and controller.
    ///
    /// - Parameters:
    ///   - controller: Shared proxy rule controller.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    ///   - checkProxyReachability: Optional pre-flight reachability probe for forced proxy endpoints.
    init(
        controller: ProxyController,
        spaceID: UUID?,
        checkProxyReachability: (@Sendable (ProxyEndpoint) async -> Bool)? = nil
    ) {
        self.controller = controller
        self.spaceID = spaceID
        self.checkProxyReachability = checkProxyReachability
    }

    deinit {
        if let token = observerToken {
            let controller = self.controller
            Task { @MainActor in controller.removeObserver(token) }
        }
    }

    /// Current policy revision used to invalidate Instant Back caches when proxy rules change.
    var revision: UInt64 { controller.revision }

    /// The whole route that this space’s pages must follow now, for both engines.
    var route: ChromiumProxyConfig { chromiumPolicy.rules }

    /// Whether the rules can’t be verified, so nothing may open.
    var lockedOut: Bool { controller.engine.lockedOut }

    /// Whether this space may download files while its rules apply.
    var allowsDownloads: Bool { controller.configuration.permits(.downloads, in: spaceID) }

    /// Follows the same rules in a session with its own website storage.
    func separate() -> WebKitProxyBridge {
        WebKitProxyBridge(controller: controller, spaceID: spaceID, checkProxyReachability: checkProxyReachability)
    }

    /// WebKit offers no route attestation for a peer connection.
    var restrictPeers: Bool {
        controller.engine.lockedOut || controller.configuration.isActive(for: spaceID)
    }

    /// Checks a transfer against its space before starting or following a redirect.
    ///
    /// - Parameter url: A verified HTTPS address.
    /// - Returns: False for a paused feature, a denied route or a missing dynamic promotion.
    func allowsDownload(_ url: URL) -> Bool {
        guard allowsDownloads else { return false }
        switch controller.decision(for: url, spaceID: spaceID) {
        case .blocked: return false
        case .proxy(let endpoint, _):
            let (host, path) = Self.target(url)
            return !controller.engine.needsPromotion(host: host, path: path, spaceID: spaceID)
                || promotedHosts[endpoint.id]?.contains(host) == true
        case .direct, .localIntercept: return true
        }
    }

    /// Starts forwarding live policy changes to a storage owner (such as ``WebKitStorage``).
    ///
    /// - Parameters:
    ///   - pages: Counts the open Chromium pages that new rules would reload.
    ///   - handler: Main-actor callback invoked whenever effective proxy rules change.
    func observeUpdates(pages: @escaping () -> Int = { 0 }, _ handler: @escaping () -> Void) {
        onUpdate = handler
        if let token = observerToken { controller.removeObserver(token) }
        observerToken = controller.addObserver(
            interrupts: { [weak self] proposed in
                let open = pages()
                guard let self, open > 0 else { return 0 }
                let next = ChromiumProxyConfig.build(engine: ProxyRuleEngine(configuration: proposed), spaceID: spaceID)
                return next == route ? 0 : open
            }
        ) { [weak self] in
            self?.forgetHosts()
            self?.onUpdate?()
        }
    }

    /// The rules and passwords that this space’s Chromium profile needs now.
    var chromiumPolicy: ChromiumPolicy {
        if let chromium, chromium.revision == revision { return chromium.policy }
        let base = controller.chromiumConfig(for: spaceID)
        let policy = ChromiumPolicy(
            rules: base,
            config: promotedHosts.isEmpty
                ? base : controller.chromiumConfig(for: spaceID, promotedHosts: promotedHosts),
            logins: controller.activeEndpointCredentials(for: spaceID))
        chromium = (revision, policy)
        return policy
    }

    private func forgetHosts() {
        promotedHosts.removeAll()
        directHosts.removeAll()
        chromium = nil
        blockList = nil
    }

    private static func target(_ url: URL) -> (host: String, path: String) {
        (ProxyEndpoint.cleanHost(url.host() ?? ""), url.path().isEmpty ? "/" : url.path().lowercased())
    }

    /// Names a host in the engines’ settings when its rule isn’t a domain that they can match by themselves.
    ///
    /// - Parameters:
    ///   - url: The address about to open.
    ///   - decision: The current decision for it.
    /// - Returns: False when a required proxy can’t be set, so the address must not open.
    func openRoute(to url: URL, _ decision: ProxyDecision) -> Bool {
        let (host, path) = Self.target(url)
        guard controller.engine.needsPromotion(host: host, path: path, spaceID: spaceID) else { return true }
        let full = directHosts.count + promotedHosts.values.reduce(0, { $0 + $1.count }) >= 256
        switch decision {
        case .proxy(let endpoint, _):
            if promotedHosts[endpoint.id]?.contains(host) == true { return true }
            guard !host.isEmpty, !full else { return false }
            promotedHosts[endpoint.id, default: []].insert(host)
        case .direct:
            // Without room the host simply keeps using the space’s proxy.
            guard !host.isEmpty, !full, directHosts.insert(host).inserted else { return true }
        case .blocked, .localIntercept: return true
        }
        configuredStores.removeAllObjects()
        chromium = nil
        blockList = nil
        return true
    }

    /// Synchronously applies the current fail-closed `[Network.ProxyConfiguration]` to a `WKWebsiteDataStore`.
    ///
    /// - Parameter store: The WebKit data store to configure before creating views or starting loads.
    func apply(to store: WKWebsiteDataStore) {
        // Assigning identical configurations can interrupt other loads in this store.
        if configuredRevision != revision {
            configuredRevision = revision
            configuredStores.removeAllObjects()
            forgetHosts()
        }
        guard !configuredStores.contains(store) else { return }
        store.proxyConfigurations = controller.networkConfigurations(
            for: spaceID, promotedHosts: promotedHosts, directHosts: directHosts)
        configuredStores.add(store)
    }

    /// Verifies TCP reachability of a forced proxy server before allowing navigation.
    ///
    /// - Parameter endpoint: Required proxy server endpoint.
    /// - Returns: True only if the proxy server accepted a TCP connection.
    func checkReachability(of endpoint: ProxyEndpoint) async -> Bool {
        if let checkProxyReachability {
            return await checkProxyReachability(endpoint)
        }
        let probe = await controller.probeEndpoint(endpoint.id)
        if case .reachable = probe { return true }
        return false
    }

    /// Checks the current route and rejects a probe completed under superseded rules.
    ///
    /// - Parameter url: A candidate navigation in this bridge's space.
    /// - Returns: The evaluated decision, blocked if the required endpoint could not be confirmed.
    func checkedDecision(for url: URL) async -> ProxyDecision {
        if !controller.ready { await controller.load() }
        let version = revision
        let decision = controller.decision(for: url, spaceID: spaceID)
        guard let endpoint = decision.forcedEndpoint else { return decision }
        let reachable = await checkReachability(of: endpoint)
        guard revision == version, !Task.isCancelled else {
            let current = controller.decision(for: url, spaceID: spaceID)
            if case .blocked = current { return current }
            return .blocked(.storageUnavailable)
        }
        return reachable ? decision : .blocked(.proxyUnreachable(endpoint.displayAddress))
    }

    /// Evaluates a navigation URL, promotes dynamic hosts into `proxyConfigurations`, installs any required
    /// subresource kill-switch `WKContentRuleList`, and fails closed on any block or compilation error.
    ///
    /// - Parameters:
    ///   - url: Candidate destination URL.
    ///   - store: The view's `WKWebsiteDataStore`.
    ///   - view: The requesting `WKWebView`.
    /// - Returns: Whether navigation may proceed or must be cancelled locally.
    func prepareNavigation(
        to url: URL,
        store: WKWebsiteDataStore,
        view: WKWebView
    ) async -> NavigationPreparation {
        if restrictPeers, !PrivateWebKit.live.disablePeerConnections(on: view.configuration.preferences).isApplied {
            return .block(.blocked(.storageUnavailable))
        }
        let decision = await checkedDecision(for: url)
        let version = revision
        apply(to: store)
        if case .blocked = decision {
            _ = await syncSubresourceRules(on: view)
            return .block(decision)
        }
        guard openRoute(to: url, decision) else { return .block(.blocked(.storageUnavailable)) }
        apply(to: store)
        let rulesInstalled = await syncSubresourceRules(on: view)
        guard rulesInstalled, revision == version, !Task.isCancelled else {
            // Fail closed: if required subresource kill-switch rules could not compile, never allow the load.
            return .block(.blocked(.storageUnavailable))
        }
        return .allow(decision)
    }

    /// The rule list for the present rules and hosts, built again only when one of them changed.
    ///
    /// - Returns: The list as WebKit reads it, or nil when nothing needs blocking, and the name of its compiled form.
    func currentBlockList() -> (json: String?, digest: String) {
        if let blockList, blockList.revision == revision { return (blockList.json, blockList.digest) }
        let json = controller.subresourceBlockListJSON(for: spaceID, promotedHosts: promotedHosts)
        let digest = json.map(Self.digest) ?? ""
        blockList = (revision, json, digest)
        return (json, digest)
    }

    /// Compiles and installs (or removes) the subresource kill-switch `WKContentRuleList` on a `WKWebView`.
    ///
    /// - Parameter view: Target `WKWebView`.
    /// - Returns: True if the required rule state is in place, or `false` if compilation failed.
    @discardableResult
    func syncSubresourceRules(on view: WKWebView) async -> Bool {
        let version = revision
        let key = ObjectIdentifier(view)
        let list = currentBlockList()
        guard let json = list.json else {
            if let existing = activeRuleLists.removeValue(forKey: key) {
                view.configuration.userContentController.remove(existing)
            }
            return true
        }
        let digest = list.digest
        let ruleList: WKContentRuleList
        if let cached = compiledRules[digest] {
            ruleList = cached
        } else {
            guard let compiled = await StarterRules.isolated(json), !Task.isCancelled,
                version == revision
            else { return false }
            if compiledRules.count >= 32 { compiledRules.removeAll() }
            compiledRules[digest] = compiled
            ruleList = compiled
        }
        guard version == revision, !Task.isCancelled else { return false }
        if let previous = activeRuleLists[key], previous !== ruleList {
            view.configuration.userContentController.remove(previous)
        }
        if activeRuleLists[key] !== ruleList {
            view.configuration.userContentController.add(ruleList)
            activeRuleLists[key] = ruleList
        }
        return true
    }

    /// Releases cached per-view rule list references when a view closes.
    ///
    /// - Parameter view: Closing `WKWebView`.
    func detach(_ view: WKWebView) {
        let key = ObjectIdentifier(view)
        if let existing = activeRuleLists.removeValue(forKey: key) {
            view.configuration.userContentController.remove(existing)
        }
    }

    /// Classifies a navigation error when the target URL was governed by a fail-closed proxy decision.
    ///
    /// Preserves certificate errors and user cancellations while surfacing unreachable/refused proxy failures
    /// as ``PageFailure/proxyBlocked``.
    ///
    /// - Parameters:
    ///   - url: The failing request URL.
    ///   - error: The error reported by WebKit.
    /// - Returns: ``PageFailure/proxyBlocked`` if a required proxy blocked or failed the connection, else `nil`.
    func classifyFailure(for url: URL?, error: any Error) -> PageFailure? {
        if (error as? URLError)?.code == .cancelled { return nil }
        if (error as? WKError)?.code == .webContentProcessTerminated { return nil }
        if PageFailure.reason(error) == .certificate { return nil }
        if controller.lockedOut || controller.configuration.manualKillSwitch {
            return .proxyBlocked
        }
        guard let url else { return nil }
        let decision = controller.decision(for: url, spaceID: spaceID)
        guard decision.isFailClosed else { return nil }
        if case .blocked = decision { return .proxyBlocked }
        // A website error, a lost internet connection and a rejected tunnel need different actions.
        if let failure = error as? URLError {
            switch failure.code {
            case .cannotConnectToHost, .networkConnectionLost, .timedOut, .userAuthenticationRequired,
                .cannotLoadFromNetwork, .badServerResponse, .unknown:
                return .proxyBlocked
            default: return nil
            }
        }
        return (error as NSError).domain == "kCFErrorDomainCFNetwork" ? .proxyBlocked : nil
    }

    private static func digest(for text: String) -> String {
        let hex = Array("0123456789abcdef")
        var out = ""
        out.reserveCapacity(16)
        for byte in SHA256.hash(data: Data(text.utf8)).prefix(8) {
            out.append(hex[Int(byte >> 4)])
            out.append(hex[Int(byte & 0x0F)])
        }
        return out
    }
}
