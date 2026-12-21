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

    /// WebKit offers no route attestation for a peer connection.
    var restrictPeers: Bool {
        controller.engine.lockedOut || controller.configuration.isActive(for: spaceID)
    }

    /// Checks a transfer against its space before starting or following a redirect.
    ///
    /// - Parameter url: A verified HTTPS address.
    /// - Returns: False for a paused feature, a denied route or a missing dynamic promotion.
    func allowsDownload(_ url: URL) -> Bool {
        guard controller.configuration.permits(.downloads, in: spaceID) else { return false }
        switch controller.decision(for: url, spaceID: spaceID) {
        case .blocked: return false
        case .proxy(let endpoint, let source):
            return !requiresPromotion(source)
                || promotedHosts[endpoint.id]?.contains(ProxyEndpoint.cleanHost(url.host() ?? "")) == true
        case .direct, .localIntercept: return true
        }
    }

    /// Starts forwarding live policy changes to a storage owner (such as ``WebKitStorage``).
    ///
    /// - Parameter handler: Main-actor callback invoked whenever effective proxy rules change.
    func observeUpdates(_ handler: @escaping () -> Void) {
        onUpdate = handler
        if let token = observerToken { controller.removeObserver(token) }
        observerToken = controller.addObserver { [weak self] in
            self?.promotedHosts.removeAll()
            self?.onUpdate?()
        }
    }

    /// Synchronously applies the current fail-closed `[Network.ProxyConfiguration]` to a `WKWebsiteDataStore`.
    ///
    /// - Parameter store: The WebKit data store to configure before creating views or starting loads.
    func apply(to store: WKWebsiteDataStore) {
        // Assigning identical configurations can interrupt other loads in this store.
        if configuredRevision != revision {
            configuredRevision = revision
            configuredStores.removeAllObjects()
            promotedHosts.removeAll()
        }
        guard !configuredStores.contains(store) else { return }
        store.proxyConfigurations = controller.networkConfigurations(for: spaceID, promotedHosts: promotedHosts)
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
        if case .proxy(let endpoint, let source) = decision {
            if requiresPromotion(source), let rawHost = url.host() {
                let host = ProxyEndpoint.cleanHost(rawHost)
                guard !host.isEmpty,
                    promotedHosts[endpoint.id]?.contains(host) == true
                        || promotedHosts.values.reduce(0, { $0 + $1.count }) < 256
                else { return .block(.blocked(.storageUnavailable)) }
                if promotedHosts[endpoint.id, default: []].insert(host).inserted {
                    configuredStores.removeAllObjects()
                    apply(to: store)
                }
            }
        }
        let rulesInstalled = await syncSubresourceRules(on: view)
        guard rulesInstalled, revision == version, !Task.isCancelled else {
            // Fail closed: if required subresource kill-switch rules could not compile, never allow the load.
            return .block(.blocked(.storageUnavailable))
        }
        return .allow(decision)
    }

    private func requiresPromotion(_ source: ProxyDecision.MatchSource) -> Bool {
        switch source {
        case .spaceAllTraffic: return false
        case .globalRule(let pattern), .spaceRule(let pattern):
            if case .domain = ProxyPatternParser.parseSingle(pattern)?.kind { return false }
            return true
        }
    }

    /// Compiles and installs (or removes) the subresource kill-switch `WKContentRuleList` on a `WKWebView`.
    ///
    /// - Parameter view: Target `WKWebView`.
    /// - Returns: True if the required rule state is in place, or `false` if compilation failed.
    @discardableResult
    func syncSubresourceRules(on view: WKWebView) async -> Bool {
        let version = revision
        let promoted = Set(promotedHosts.values.flatMap { $0 })
        let key = ObjectIdentifier(view)
        guard let json = controller.subresourceBlockListJSON(for: spaceID, promotedHosts: promoted) else {
            if let existing = activeRuleLists.removeValue(forKey: key) {
                view.configuration.userContentController.remove(existing)
            }
            return true
        }
        let digest = Self.digest(for: json)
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
