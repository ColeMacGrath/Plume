import Foundation

/// How a space routes traffic outside of explicit rules.
nonisolated enum SpaceProxyMode: String, Codable, Hashable, Sendable, CaseIterable {
    /// Connect directly unless matched by a global or space rule.
    case direct
    /// Route matching rules through their assigned proxy with hard kill switch; other hosts go direct or via local intercept.
    case rules
    /// Force every non-local connection in this space through the space's default proxy with hard kill switch.
    case allTraffic

    /// Human-readable name shown in settings pickers.
    var title: String {
        switch self {
        case .direct: "Direct"
        case .rules: "By Rules"
        case .allTraffic: "All Traffic"
        }
    }
}

/// A browsing feature can pause when protection is active or follow the verified route.
nonisolated enum RoutedFeature: String, Codable, CaseIterable, Sendable {
    /// Online completions for an eligible search.
    case suggestions
    /// File transfers approved by the page owner.
    case downloads
    /// Camera, microphone and screen capture for calls.
    case calls
    /// Google Safe Browsing hash-prefix checks for eligible Chromium pages.
    case safeBrowsing
}

/// App-wide policies stored with the encrypted proxy rules.
nonisolated struct ProxyServices: Codable, Equatable, Sendable {
    /// Pause selected features while a routing policy applies.
    var paused: [RoutedFeature: Bool] = [:]
    /// Explicit consent for the system iCloud route while browsing proxies are active.
    var independentCloud = false
    /// Temporarily stop automatic and manual checks while routing rules apply.
    var pauseUpdates = false
    /// An optional required endpoint for release checks, notices and downloads.
    var updateEndpoint: UUID?
}

/// Per-space proxy preferences and site/domain overrides.
nonisolated struct SpaceProxyConfig: Codable, Equatable, Sendable {
    /// Maximum number of explicit rules stored for one space.
    static let maxRules = 512

    /// Routing mode for this space.
    var mode: SpaceProxyMode = .rules
    /// Default proxy server used when ``mode`` is ``SpaceProxyMode/allTraffic`` or when adding quick site rules.
    var defaultEndpointID: UUID?
    /// Per-site and per-domain rules scoped to this space.
    var rules: [ProxyRule] = []
    /// Whether `localhost`, `127.0.0.0/8` and `::1` bypass the space default proxy.
    var bypassLocalhost: Bool = true
    /// Whether local network names such as `nas` bypass the space default proxy.
    ///
    /// Missing means no.
    var allowsLocalNames: Bool?
    /// Missing entries inherit the app-wide choice.
    var paused: [RoutedFeature: Bool]?

    /// Domains that skip the space default proxy and can be listed in advance.
    var directDomains: Set<String> {
        Set(bypassLocalhost ? ProxyNetworkConfig.loopback : []).union(allowsLocalNames == true ? ["local"] : [])
    }
}

/// Complete validated proxy policy for all spaces, global kill-switch rules, and proxy endpoints.
nonisolated struct ProxyConfigurationSet: Codable, Equatable, Sendable {
    /// Current schema version for authenticated local storage.
    static let currentVersion = 1
    /// Maximum number of configured proxy servers.
    static let maxEndpoints = 64
    /// Maximum number of global kill-switch rules.
    static let maxGlobalRules = 1024

    /// Format version for forward-safe decoding.
    var version: Int = currentVersion
    /// Reusable proxy server definitions referenced by ID.
    var endpoints: [ProxyEndpoint] = []
    /// Rules enforced across every space, private window, local HTML viewer, and sign-in window.
    var globalRules: [ProxyRule] = []
    /// Per-space overrides keyed by ordinary space identifier.
    var spaces: [UUID: SpaceProxyConfig] = [:]
    /// Optional local debugging proxy (e.g. `127.0.0.1:9090`) used only for non-forced traffic with DIRECT failover.
    var localInterceptEndpointID: UUID?
    /// Manual panic lock that blocks all non-local traffic across the browser immediately.
    var manualKillSwitch: Bool = false
    /// Instructs engines (such as Chromium/CEF) to disable non-proxied WebRTC UDP whenever proxy rules are active.
    var blockWebRTCNonProxiedUDP: Bool = true

    /// Missing from earlier records, which use the protective defaults.
    var services: ProxyServices?

    /// Whether any space or the global configuration has an active route policy.
    var hasRoutingPolicy: Bool {
        isActive(for: nil) || spaces.keys.contains { isActive(for: $0) }
    }

    /// Checks feature consent without overriding site rules, device prompts or a lockout.
    ///
    /// - Parameters:
    ///   - feature: The requested browsing operation.
    ///   - spaceID: The owning ordinary space or nil for an isolated session.
    /// - Returns: Whether the feature may attempt its normal route checks.
    func permits(_ feature: RoutedFeature, in spaceID: UUID?) -> Bool {
        guard !manualKillSwitch else { return false }
        guard isActive(for: spaceID) else { return true }
        return !(spaceConfig(for: spaceID).paused?[feature] ?? services?.paused[feature] ?? false)
    }

    /// Empty default configuration with no rules and no endpoints.
    static let empty = Self()

    /// Looks up a valid configured endpoint by identifier.
    ///
    /// - Parameter id: Endpoint identifier referenced by a rule or space.
    /// - Returns: The matching valid endpoint, or `nil` if absent or invalid.
    func endpoint(id: UUID?) -> ProxyEndpoint? {
        guard let id, let found = endpoints.first(where: { $0.id == id }), found.isValid else { return nil }
        return found
    }

    /// Returns the space configuration for a profile, defaulting to rule-based routing.
    ///
    /// - Parameter spaceID: Ordinary space identifier, or `nil` for private/isolated sessions.
    /// - Returns: The effective space configuration.
    func spaceConfig(for spaceID: UUID?) -> SpaceProxyConfig {
        guard let spaceID else { return SpaceProxyConfig() }
        return spaces[spaceID] ?? SpaceProxyConfig()
    }

    /// Checks bounds, endpoint integrity, and ensures no CIDR rule traps loopback or a configured proxy server.
    var isValid: Bool {
        guard version == Self.currentVersion,
            endpoints.count <= Self.maxEndpoints,
            globalRules.count <= Self.maxGlobalRules,
            Set(endpoints.map(\.id)).count == endpoints.count,
            endpoints.allSatisfy(\.isValid),
            spaces.values.allSatisfy({ $0.rules.count <= SpaceProxyConfig.maxRules })
        else { return false }

        let allRules = globalRules + spaces.values.flatMap(\.rules)
        for rule in allRules {
            guard !rule.pattern.isEmpty, rule.pattern.utf8.count <= 512 else { return false }
            if case .cidr(let range) = rule.kind {
                if range.containsLoopback { return false }
                if endpoints.contains(where: { range.contains(host: $0.host) }) { return false }
            }
        }
        return true
    }

    /// Names the servers that a space’s traffic can reach, so it never holds a password for another one.
    ///
    /// - Parameter spaceID: Ordinary space identifier, or `nil` for private/isolated sessions.
    /// - Returns: Identifiers from the rules for all spaces, the space’s own rules and its default.
    func endpointIDs(for spaceID: UUID?) -> Set<UUID> {
        let space = spaceConfig(for: spaceID)
        let rules = globalRules + (space.mode == .direct ? [] : space.rules)
        var result = Set(
            rules.compactMap { rule -> UUID? in
                guard rule.enabled, case .proxy(let id) = rule.action else { return nil }
                return id
            })
        if space.mode == .allTraffic, let id = space.defaultEndpointID { result.insert(id) }
        if let id = localInterceptEndpointID { result.insert(id) }
        return result
    }

    /// Whether any space, or private windows, need a proxy or the kill switch now.
    var isActive: Bool { isActive(for: nil) || spaces.keys.contains { isActive(for: $0) } }

    /// Whether any proxy rule, space-wide proxy, local intercept, or manual kill switch is active for a space.
    ///
    /// - Parameter spaceID: Ordinary space identifier, or `nil` for private/isolated sessions.
    /// - Returns: True if the space requires non-default proxy or kill-switch enforcement.
    func isActive(for spaceID: UUID?) -> Bool {
        if manualKillSwitch { return true }
        if globalRules.contains(where: \.enabled) { return true }
        if localInterceptEndpointID != nil { return true }
        let config = spaceConfig(for: spaceID)
        if config.mode == .allTraffic { return true }
        if config.mode == .rules && config.rules.contains(where: \.enabled) { return true }
        return false
    }
}

/// Deterministic routing outcome produced by ``ProxyRuleEngine``.
nonisolated enum ProxyDecision: Equatable, Sendable {
    /// Why a connection must use a forced proxy.
    nonisolated enum MatchSource: Equatable, Sendable {
        /// Matched a global rule applied to every space and private window.
        case globalRule(String)
        /// Matched a rule scoped to the current space or site.
        case spaceRule(String)
        /// Routed by the space's all-traffic proxy setting.
        case spaceAllTraffic
    }

    /// Why a connection was blocked locally so zero bytes leave the Mac.
    nonisolated enum BlockReason: Equatable, Sendable {
        /// The user enabled the manual kill switch.
        case manualKillSwitch
        /// Encrypted proxy settings could not be verified, so traffic fails closed.
        case storageUnavailable
        /// A previously direct renderer must close before a protected route is used.
        case routeChanged
        /// A matching rule or all-traffic space points to a missing or invalid proxy server.
        case missingEndpoint(String)
        /// An explicit block rule matched the destination.
        case explicitBlockRule(String)
        /// The required proxy server failed pre-flight reachability, so no traffic left the device.
        case proxyUnreachable(String)
    }

    /// Send directly without a proxy.
    case direct
    /// Route non-forced traffic through an optional local debugging proxy that may fail over to direct.
    case localIntercept(ProxyEndpoint)
    /// Force traffic through a specific proxy with fail-closed kill switch (`allowFailover = false`).
    case proxy(ProxyEndpoint, source: MatchSource)
    /// Block locally before any packet or DNS query leaves the Mac.
    case blocked(BlockReason)

    /// Whether this decision enforces a hard fail-closed boundary (forced proxy or explicit block).
    var isFailClosed: Bool {
        switch self {
        case .proxy, .blocked: true
        case .direct, .localIntercept: false
        }
    }

    /// The forced proxy endpoint when traffic must traverse a required proxy.
    var forcedEndpoint: ProxyEndpoint? {
        if case .proxy(let endpoint, _) = self { return endpoint }
        return nil
    }
}

/// Evaluates proxy routing decisions deterministically with strict fail-closed semantics.
nonisolated struct ProxyRuleEngine: Equatable, Sendable {
    /// Validated configuration snapshot.
    let configuration: ProxyConfigurationSet
    /// True when encrypted proxy storage failed verification and every remote request must fail closed.
    let lockedOut: Bool

    /// Creates a rule evaluator for a validated configuration and lockout state.
    ///
    /// - Parameters:
    ///   - configuration: Current proxy servers and rules.
    ///   - lockedOut: True if persistent proxy settings failed integrity checks.
    init(configuration: ProxyConfigurationSet, lockedOut: Bool = false) {
        self.configuration = configuration
        self.lockedOut = lockedOut
    }

    /// Evaluates the routing decision for a destination URL in a given space.
    ///
    /// - Parameters:
    ///   - url: Candidate destination URL.
    ///   - spaceID: Owning space identifier, or `nil` for private, preview, or local HTML sessions.
    /// - Returns: The fail-closed routing decision.
    func decision(for url: URL, spaceID: UUID?) -> ProxyDecision {
        guard let rawHost = url.host(), !rawHost.isEmpty else {
            return lockedOut || configuration.manualKillSwitch ? .blocked(.manualKillSwitch) : .direct
        }
        let host = ProxyEndpoint.cleanHost(rawHost)
        let path = url.path().isEmpty ? "/" : url.path().lowercased()
        return decision(host: host, port: url.port, path: path, spaceID: spaceID)
    }

    /// Evaluates the routing decision for a normalized host and path.
    ///
    /// Precedence:
    /// 1. Storage lockout or manual kill switch (always fail closed for non-local hosts).
    /// 2. Blocked paths. No other rule reopens one.
    /// 3. Global rules (sorted by specificity: CIDR > host+path > domain > glob > token/path).
    /// 4. Space rules (same specificity order; skipped when space mode is ``SpaceProxyMode/direct``).
    /// 5. Localhost, and local network names when the person allowed them.
    /// 6. Space ``SpaceProxyMode/allTraffic`` default proxy (fails closed if endpoint is missing!).
    /// 7. Optional non-forced local intercept proxy, otherwise direct.
    ///
    /// - Parameters:
    ///   - host: Normalized lowercase hostname or IP literal.
    ///   - port: Optional destination TCP port.
    ///   - path: Lowercase URL path beginning with `/`.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    /// - Returns: Deterministic routing decision.
    func decision(host: String, port: Int? = nil, path: String = "/", spaceID: UUID?) -> ProxyDecision {
        let host = ProxyEndpoint.cleanHost(host)
        let path = path.isEmpty ? "/" : path.lowercased()

        if lockedOut {
            return .blocked(.storageUnavailable)
        }
        if configuration.manualKillSwitch {
            return ProxyEndpoint.isLoopbackHost(host) ? .direct : .blocked(.manualKillSwitch)
        }

        // These are page requests. The transport opens its own connection to the selected proxy.
        let space = configuration.spaceConfig(for: spaceID)
        let spaceRules = space.mode == .direct ? [] : space.rules

        for rules in [configuration.globalRules, spaceRules] {
            if let blocked = rules.first(where: { $0.blocksPath && $0.matches(host: host, path: path) }) {
                return .blocked(.explicitBlockRule(blocked.pattern))
            }
        }
        // Rules for all spaces also apply in private windows, and a space can't bypass them.
        if let rule = bestMatch(in: configuration.globalRules, host: host, path: path) {
            return resolve(rule: rule, isGlobal: true)
        }
        if let rule = bestMatch(in: spaceRules, host: host, path: path) {
            return resolve(rule: rule, isGlobal: false)
        }

        let loopback = ProxyEndpoint.isLoopbackHost(host)
        let localName = ProxyEndpoint.isLocalName(host)
        if space.mode == .allTraffic {
            if loopback && space.bypassLocalhost || localName && space.allowsLocalNames == true { return .direct }
            // Fails closed if the default endpoint is missing or invalid.
            guard let endpoint = configuration.endpoint(id: space.defaultEndpointID) else {
                return .blocked(.missingEndpoint("Space default proxy"))
            }
            return .proxy(endpoint, source: .spaceAllTraffic)
        }

        // Optional local debugging intercept proxy for non-forced traffic only.
        if !loopback, !localName, let local = configuration.endpoint(id: configuration.localInterceptEndpointID) {
            return .localIntercept(local)
        }
        return .direct
    }

    /// Lists the rules that choose a route in a space, the deciding one first.
    ///
    /// - Parameter spaceID: Owning ordinary space identifier, or nil for private and isolated sessions.
    /// - Returns: Enabled rules for all spaces, followed by the space’s own.
    func routingRules(for spaceID: UUID?) -> [ProxyRule] {
        let space = configuration.spaceConfig(for: spaceID)
        return [configuration.globalRules, space.mode == .direct ? [] : space.rules].flatMap { rules in
            rules.filter { $0.enabled && $0.routed != nil }.sorted { $0.precedes($1) }
        }
    }

    /// Lists the enabled rules that block a path in a space.
    ///
    /// - Parameter spaceID: Owning ordinary space identifier, or nil for private and isolated sessions.
    /// - Returns: Rules for all spaces, followed by the space’s own.
    func blockedPaths(for spaceID: UUID?) -> [ProxyRule] {
        let space = configuration.spaceConfig(for: spaceID)
        return (configuration.globalRules + (space.mode == .direct ? [] : space.rules))
            .filter { $0.enabled && $0.blocksPath }
    }

    /// Whether WebKit needs a host named in its settings before it follows a decision.
    ///
    /// WebKit’s settings only know domains. Any other rule matches hosts that nobody can list in advance.
    ///
    /// - Parameters:
    ///   - host: Normalized destination host.
    ///   - path: Lowercase URL path.
    ///   - spaceID: Owning ordinary space identifier, or nil for private and isolated sessions.
    /// - Returns: True when the settings can’t cover the host by themselves.
    func needsPromotion(host: String, path: String, spaceID: UUID?) -> Bool {
        let space = configuration.spaceConfig(for: spaceID)
        let rule =
            bestMatch(in: configuration.globalRules, host: host, path: path)
            ?? (space.mode == .direct ? nil : bestMatch(in: space.rules, host: host, path: path))
        if let rule {
            if case .domain = rule.routed { return false }
            return true
        }
        // The default proxy covers every other host, so only an exception for this one needs a name.
        return space.mode == .allTraffic && decision(host: host, path: path, spaceID: spaceID) == .direct
            && !space.directDomains.contains { ProxyRule.hostMatchesDomain(host, domain: $0) }
    }

    /// Evaluates the routing decision for a verified site authority (`host` or `host:port`).
    ///
    /// - Parameters:
    ///   - authority: Verified authority string.
    ///   - spaceID: Owning space identifier.
    /// - Returns: Routing decision for the authority's root path.
    func decision(forAuthority authority: String, spaceID: UUID?) -> ProxyDecision {
        let host: String
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            host = String(authority[authority.index(after: authority.startIndex)..<close])
        } else if let colon = authority.lastIndex(of: ":"), authority.firstIndex(of: ":") == colon {
            host = String(authority[..<colon])
        } else {
            host = authority
        }
        return decision(host: host, path: "/", spaceID: spaceID)
    }

    private func bestMatch(in rules: [ProxyRule], host: String, path: String) -> ProxyRule? {
        var winner: ProxyRule?
        for rule in rules where rule.routes(host: host, path: path) {
            if winner.map({ rule.precedes($0) }) ?? true { winner = rule }
        }
        return winner
    }

    private func resolve(rule: ProxyRule, isGlobal: Bool) -> ProxyDecision {
        switch rule.action {
        case .proxy(let endpointID):
            guard let endpoint = configuration.endpoint(id: endpointID) else {
                return .blocked(.missingEndpoint(rule.pattern))
            }
            return .proxy(
                endpoint,
                source: isGlobal ? .globalRule(rule.pattern) : .spaceRule(rule.pattern)
            )
        case .direct:
            return .direct
        case .block:
            return .blocked(.explicitBlockRule(rule.pattern))
        }
    }
}
