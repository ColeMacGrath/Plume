import Foundation
import Network
import Observation
import Synchronization

/// Result of a one-shot on-demand TCP reachability check against a configured proxy endpoint.
nonisolated enum ProxyProbeState: Equatable, Sendable {
    /// No check has been run since the endpoint changed.
    case idle
    /// Checking TCP reachability to the proxy host and port.
    case checking
    /// The proxy accepted a TCP connection within the timeout.
    case reachable(milliseconds: Int)
    /// The proxy could not be reached; forced traffic will fail closed.
    case unreachable
}

/// Scope for adding, toggling, or deleting a proxy rule.
nonisolated enum ProxyRuleScope: Equatable, Sendable {
    /// Applies across every ordinary space, private window, preview, and local HTML tab.
    case global
    /// Applies only to one ordinary space.
    case space(UUID)
}

/// Coordinates live proxy rules, fail-closed lockout state, and on-demand endpoint verification across spaces.
@Observable final class ProxyController {
    /// Current validated configuration snapshot.
    private(set) var configuration: ProxyConfigurationSet
    /// Whether persistent settings have finished loading.
    private(set) var ready: Bool
    /// Whether a storage write is currently in flight.
    private(set) var busy = false
    /// Whether the most recent save failed.
    private(set) var saveFailed = false
    /// Fail-closed lockout engaged when encrypted proxy storage cannot be verified.
    private(set) var lockedOut = false
    /// Monotonic counter incremented on every effective policy change so attached engines reapply immediately.
    private(set) var revision: UInt64 = 1
    /// On-demand reachability status keyed by endpoint identifier (never populated by polling).
    private(set) var probeStates: [UUID: ProxyProbeState] = [:]

    @ObservationIgnored private var probes: [UUID: Task<ProxyProbeState, Never>] = [:]

    #if DEBUG
        /// Replaces the TCP handshake in offline recovery tests only.
        @ObservationIgnored var fixtureProbe: ((ProxyEndpoint) async -> ProxyProbeState)?
    #endif

    private let store: (any ProxyStore)?
    private let credentials: (any ProxyCredentialStore)?
    @ObservationIgnored private var memoryCredentials: [UUID: ProxyCredential] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var observers: [UUID: () -> Void] = [:]

    /// Creates a proxy controller backed by encrypted persistence in Release or memory in Debug/tests.
    ///
    /// - Parameters:
    ///   - store: Optional encrypted store. When `nil` in Debug/tests, starts ready in memory.
    ///   - credentials: Optional Keychain credential store.
    ///   - initial: Initial in-memory configuration for previews and tests.
    init(
        store: (any ProxyStore)? = nil,
        credentials: (any ProxyCredentialStore)? = nil,
        initial: ProxyConfigurationSet = .empty
    ) {
        self.store = store
        self.credentials = credentials
        self.configuration = initial.isValid ? initial : .empty
        self.ready = store == nil
    }

    /// Snapshot of the active rule engine incorporating the current lockout posture.
    var engine: ProxyRuleEngine {
        ProxyRuleEngine(configuration: configuration, lockedOut: lockedOut || !ready)
    }

    /// Loads encrypted proxy settings once, failing closed into ``lockedOut`` on corruption or decryption failure.
    func load() async {
        if ready { return }
        if let loading {
            await loading.value
            return
        }
        busy = true
        let job = Task {
            defer { busy = false }
            do {
                guard let store else {
                    ready = true
                    return
                }
                let loaded = try await store.load() ?? .empty
                guard loaded.isValid else { throw LocalStorage.Failure.invalid }
                configuration = loaded
                lockedOut = false
                saveFailed = false
                ready = true
                notifyChange()
            } catch {
                // Fail closed: never silently fall back to direct connections when rules cannot be verified.
                lockedOut = true
                saveFailed = true
                ready = true
                notifyChange()
            }
        }
        loading = job
        await job.value
        loading = nil
    }

    /// Registers a live observer (such as a space's `WebKitStorage`) notified whenever effective proxy rules change.
    ///
    /// - Parameter handler: Main-actor callback invoked on each revision bump.
    /// - Returns: Token to pass to ``removeObserver(_:)``.
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    /// Removes a previously registered policy change observer.
    ///
    /// - Parameter token: Token returned by ``addObserver(_:)``.
    func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    /// Evaluates the routing decision for a destination URL in a space.
    ///
    /// - Parameters:
    ///   - url: Candidate destination URL.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    /// - Returns: Deterministic fail-closed routing decision.
    func decision(for url: URL, spaceID: UUID?) -> ProxyDecision {
        engine.decision(for: url, spaceID: spaceID)
    }

    /// Evaluates the routing decision for a verified site authority (`host` or `host:port`).
    ///
    /// - Parameters:
    ///   - authority: Verified authority string.
    ///   - spaceID: Owning ordinary space identifier.
    /// - Returns: Deterministic routing decision.
    func decision(forAuthority authority: String, spaceID: UUID?) -> ProxyDecision {
        engine.decision(forAuthority: authority, spaceID: spaceID)
    }

    /// Builds `[Network.ProxyConfiguration]` for a `WKWebsiteDataStore` or `URLSessionConfiguration`.
    ///
    /// - Parameters:
    ///   - spaceID: Owning space identifier, or `nil` for private/isolated sessions.
    ///   - promotedHosts: Dynamically promoted exact hosts per endpoint identifier.
    /// - Returns: Ordered fail-closed Apple Network proxy configurations.
    func networkConfigurations(
        for spaceID: UUID?,
        promotedHosts: [UUID: Set<String>] = [:]
    ) -> [ProxyConfiguration] {
        ProxyNetworkConfig.configurations(
            engine: engine,
            spaceID: spaceID,
            promotedHosts: promotedHosts,
            credentials: currentCredentials()
        )
    }

    /// Builds the WebKit subresource kill-switch content rule list JSON for a space.
    ///
    /// - Parameters:
    ///   - spaceID: Owning space identifier.
    ///   - promotedHosts: Exact hosts already protected in `proxyConfigurations`.
    /// - Returns: Content blocker JSON, or `nil` if no subresource blocks are needed.
    func subresourceBlockListJSON(for spaceID: UUID?, promotedHosts: Set<String> = []) -> String? {
        ProxyNetworkConfig.subresourceBlockListJSON(
            engine: engine,
            spaceID: spaceID,
            promotedHosts: promotedHosts
        )
    }

    /// Builds the Chromium/CEF proxy preference bundle for a space.
    ///
    /// - Parameter spaceID: Owning space identifier.
    /// - Returns: Fail-closed Chromium/CEF proxy and leak-prevention configuration.
    func chromiumConfig(for spaceID: UUID?) -> ChromiumProxyConfig {
        ChromiumProxyConfig.build(engine: engine, spaceID: spaceID)
    }

    /// Returns active in-memory proxy credentials keyed by endpoint host and port for team-signed engines.
    ///
    /// - Returns: Validated endpoint host, port, and Keychain credentials.
    func activeEndpointCredentials() -> [(host: String, port: UInt16, credential: ProxyCredential)] {
        let map = currentCredentials()
        var list: [(host: String, port: UInt16, credential: ProxyCredential)] = []
        for endpoint in configuration.endpoints {
            guard endpoint.isValid, let cred = map[endpoint.id] else { continue }
            list.append((host: endpoint.host, port: endpoint.port, credential: cred))
        }
        return list
    }

    /// Adds a validated proxy server endpoint with optional Keychain credentials.
    ///
    /// - Parameters:
    ///   - endpoint: Validated endpoint definition.
    ///   - credential: Optional username/password stored outside the rule file.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func addEndpoint(_ endpoint: ProxyEndpoint, credential: ProxyCredential? = nil) async -> Bool {
        var next = configuration
        var entry = endpoint
        guard entry.isValid, next.endpoints.count < ProxyConfigurationSet.maxEndpoints else { return false }
        if let credential, !credential.username.isEmpty {
            let credID = entry.credentialID ?? UUID()
            entry.credentialID = credID
            do {
                try saveCredential(credential, for: credID)
            } catch {
                saveFailed = true
                return false
            }
        }
        next.endpoints.append(entry)
        return await commit(next)
    }

    /// Removes a proxy endpoint; any rules still referencing it will fail closed until updated.
    ///
    /// - Parameter id: Endpoint identifier to remove.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func removeEndpoint(_ id: UUID) async -> Bool {
        guard let existing = configuration.endpoints.first(where: { $0.id == id }) else { return false }
        var next = configuration
        next.endpoints.removeAll { $0.id == id }
        if next.localInterceptEndpointID == id { next.localInterceptEndpointID = nil }
        let saved = await commit(next)
        if saved {
            probeStates[id] = nil
            if let credID = existing.credentialID {
                removeCredential(for: credID)
            }
        }
        return saved
    }

    /// Updates a space's proxy mode, default server, and localhost bypass setting.
    ///
    /// - Parameters:
    ///   - mode: New routing mode for the space.
    ///   - defaultEndpointID: Optional default proxy server identifier.
    ///   - bypassLocalhost: Whether loopback and single-label hosts bypass the default proxy.
    ///   - spaceID: Target ordinary space identifier.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func setSpacePolicy(
        mode: SpaceProxyMode,
        defaultEndpointID: UUID?,
        bypassLocalhost: Bool = true,
        for spaceID: UUID
    ) async -> Bool {
        var next = configuration
        var config = next.spaceConfig(for: spaceID)
        config.mode = mode
        config.defaultEndpointID = defaultEndpointID
        config.bypassLocalhost = bypassLocalhost
        next.spaces[spaceID] = config
        return await commit(next)
    }

    /// Parses and appends one or many rules from raw user input (arrays, commas, URLs, domains, tokens, globs, CIDRs).
    ///
    /// Rejects any CIDR that contains loopback or a configured proxy server so the browser never deadlocks itself.
    ///
    /// - Parameters:
    ///   - text: Raw pattern text pasted or typed by the user.
    ///   - action: Proxy, direct, or block action to assign to accepted rules.
    ///   - scope: Global or space-specific scope.
    /// - Returns: Count of added rules and list of rejected entries.
    func addRules(from text: String, action: ProxyRuleAction, scope: ProxyRuleScope) async -> (
        added: Int, rejected: [String]
    ) {
        let parsed = ProxyPatternParser.parseBulk(text)
        var rejected = parsed.rejected
        var next = configuration

        var existingList: [ProxyRule]
        let limit: Int
        switch scope {
        case .global:
            existingList = next.globalRules
            limit = ProxyConfigurationSet.maxGlobalRules
        case .space(let id):
            existingList = next.spaceConfig(for: id).rules
            limit = SpaceProxyConfig.maxRules
        }

        var existingPatterns = Set(existingList.map(\.pattern))
        var addedCount = 0

        for item in parsed.accepted {
            if case .cidr(let range) = item.kind {
                if range.containsLoopback || next.endpoints.contains(where: { range.contains(host: $0.host) }) {
                    rejected.append(item.pattern)
                    continue
                }
            }
            if existingPatterns.contains(item.pattern) { continue }
            guard existingList.count < limit else {
                rejected.append(item.pattern)
                continue
            }
            existingList.append(ProxyRule(pattern: item.pattern, kind: item.kind, action: action))
            existingPatterns.insert(item.pattern)
            addedCount += 1
        }

        guard addedCount > 0 else { return (0, rejected) }
        switch scope {
        case .global:
            next.globalRules = existingList
        case .space(let id):
            var config = next.spaceConfig(for: id)
            config.rules = existingList
            if config.mode == .direct { config.mode = .rules }
            next.spaces[id] = config
        }
        let saved = await commit(next)
        return (saved ? addedCount : 0, rejected)
    }

    /// Sets or clears a per-site proxy override for a verified site authority in the given space.
    ///
    /// - Parameters:
    ///   - authority: Verified site authority (`host` or `host:port`).
    ///   - action: Proxy, direct, or block action, or `nil` to remove the site override and follow space/global rules.
    ///   - spaceID: Owning ordinary space identifier.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func setSiteOverride(authority: String, action: ProxyRuleAction?, in spaceID: UUID) async -> Bool {
        let host: String
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            host = String(authority[authority.index(after: authority.startIndex)..<close])
        } else if let colon = authority.lastIndex(of: ":"), authority.firstIndex(of: ":") == colon {
            host = String(authority[..<colon])
        } else {
            host = authority
        }
        guard let parsed = ProxyPatternParser.parseSingle(host) else { return false }
        var next = configuration
        var space = next.spaceConfig(for: spaceID)
        space.rules.removeAll { $0.pattern == parsed.pattern }
        if let action {
            guard space.rules.count < SpaceProxyConfig.maxRules else { return false }
            space.rules.insert(ProxyRule(pattern: parsed.pattern, kind: parsed.kind, action: action), at: 0)
            if space.mode == .direct { space.mode = .rules }
        }
        next.spaces[spaceID] = space
        return await commit(next)
    }

    /// Removes one rule by identifier from the chosen scope.
    ///
    /// - Parameters:
    ///   - id: Rule identifier to remove.
    ///   - scope: Global or space scope.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func removeRule(_ id: UUID, scope: ProxyRuleScope) async -> Bool {
        var next = configuration
        switch scope {
        case .global:
            next.globalRules.removeAll { $0.id == id }
        case .space(let spaceID):
            var space = next.spaceConfig(for: spaceID)
            space.rules.removeAll { $0.id == id }
            next.spaces[spaceID] = space
        }
        return await commit(next)
    }

    /// Toggles whether a single rule is enabled.
    ///
    /// - Parameters:
    ///   - id: Rule identifier.
    ///   - scope: Global or space scope.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func toggleRule(_ id: UUID, scope: ProxyRuleScope) async -> Bool {
        var next = configuration
        switch scope {
        case .global:
            guard let index = next.globalRules.firstIndex(where: { $0.id == id }) else { return false }
            next.globalRules[index].enabled.toggle()
        case .space(let spaceID):
            var space = next.spaceConfig(for: spaceID)
            guard let index = space.rules.firstIndex(where: { $0.id == id }) else { return false }
            space.rules[index].enabled.toggle()
            next.spaces[spaceID] = space
        }
        return await commit(next)
    }

    /// Configures or clears the optional local debugging intercept proxy for non-forced traffic.
    ///
    /// - Parameter endpointID: Endpoint identifier, or `nil` for direct non-forced traffic.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func setLocalInterceptEndpoint(_ endpointID: UUID?) async -> Bool {
        var next = configuration
        if let endpointID, next.endpoint(id: endpointID) == nil { return false }
        next.localInterceptEndpointID = endpointID
        return await commit(next)
    }

    /// Whether a CloudKit operation may use the system connection.
    var allowsCloud: Bool {
        ready && !lockedOut && !configuration.manualKillSwitch
            && (!configuration.hasRoutingPolicy || configuration.services?.independentCloud == true)
    }

    /// Resolves a single route for downloads Plume starts by itself and all their allowed redirects.
    ///
    /// - Parameters:
    ///   - hosts: Every host the download can reach. The default is Plume’s own update feed.
    ///   - everySpace: Whether each space’s rules must allow the route too, for a download that serves all of them.
    /// - Returns: Nil for a blocked or conflicting route, or an empty list for permitted system routing.
    func updateRoute(
        hosts: [String] = ["github.com", "release-assets.githubusercontent.com"], everySpace: Bool = false
    ) -> [ProxyConfiguration]? {
        guard ready, !busy, !lockedOut, !saveFailed, !configuration.manualKillSwitch else { return nil }
        let services = configuration.services ?? ProxyServices()
        guard !services.pauseUpdates || !configuration.hasRoutingPolicy else { return nil }
        var required = services.updateEndpoint
        let spaces: [UUID?] = [nil] + (everySpace ? configuration.spaces.keys.map { $0 } : [])
        let rules =
            configuration.globalRules
            + (everySpace ? configuration.spaces.values.filter { $0.mode != .direct }.flatMap(\.rules) : [])
        for host in hosts {
            // Redirect paths are unknown until the response. A path rule cannot be ignored.
            for rule in rules where rule.enabled {
                if case .subpath(let domain, _) = rule.kind,
                    domain.map({ ProxyRule.hostMatchesDomain(host, domain: $0) }) ?? true
                {
                    return nil
                }
            }
            for space in spaces {
                switch decision(forAuthority: host, spaceID: space) {
                case .blocked: return nil
                case .direct: continue
                case .localIntercept(let endpoint), .proxy(let endpoint, _):
                    guard required == nil || required == endpoint.id else { return nil }
                    required = endpoint.id
                }
            }
        }
        guard let required else { return [] }
        guard let endpoint = configuration.endpoint(id: required) else { return nil }
        let credential = currentCredentials()[required]
        guard endpoint.credentialID == nil || credential != nil,
            let route = ProxyNetworkConfig.makeConfiguration(
                for: endpoint, allowFailover: false, credential: credential)
        else { return nil }
        return [route]
    }

    /// Persists a change to app-wide services under the existing authenticated policy.
    ///
    /// - Parameter edit: A synchronous edit to the current choices.
    func changeServices(_ edit: (inout ProxyServices) -> Void) async {
        var next = configuration
        var services = next.services ?? ProxyServices()
        edit(&services)
        next.services = services
        _ = await commit(next)
    }

    /// Saves a per-space pause preference or restores inheritance.
    ///
    /// - Parameters:
    ///   - feature: The affected service.
    ///   - paused: Nil to inherit.
    ///   - spaceID: The owning space.
    func setOverride(_ feature: RoutedFeature, paused: Bool?, in spaceID: UUID) async {
        var next = configuration
        var space = next.spaceConfig(for: spaceID)
        var choices = space.paused ?? [:]
        choices[feature] = paused
        space.paused = choices.isEmpty ? nil : choices
        next.spaces[spaceID] = space
        _ = await commit(next)
    }

    /// Arms or disarms the manual panic kill switch across all spaces and windows.
    ///
    /// - Parameter armed: True to block all non-local traffic immediately.
    /// - Returns: True if saved cleanly.
    @discardableResult
    func setManualKillSwitch(_ armed: Bool) async -> Bool {
        var next = configuration
        next.manualKillSwitch = armed
        return await commit(next)
    }

    /// Explicitly resets corrupted storage back to an empty configuration at the user’s request.
    ///
    /// Requires explicit acknowledgment of the lockout warning.
    ///
    /// - Returns: True if the fresh configuration persisted cleanly.
    @discardableResult
    func resetAfterLockout() async -> Bool {
        guard lockedOut else { return true }
        busy = true
        defer { busy = false }
        do {
            try await store?.save(.empty)
            configuration = .empty
            lockedOut = false
            saveFailed = false
            notifyChange()
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    /// Removes per-space proxy rules when a space is permanently deleted.
    ///
    /// - Parameter spaceID: Deleted space identifier.
    func removeSpace(_ spaceID: UUID) async {
        guard configuration.spaces[spaceID] != nil else { return }
        var next = configuration
        next.spaces[spaceID] = nil
        _ = await commit(next)
    }

    /// Runs a single on-demand TCP connect check against the configured proxy server only.
    ///
    /// Never resolves or contacts any destination website, and never schedules repeating checks.
    ///
    /// - Parameter endpointID: Endpoint identifier to probe.
    /// - Returns: Resulting reachability state.
    @discardableResult
    func probeEndpoint(_ endpointID: UUID) async -> ProxyProbeState {
        guard let endpoint = configuration.endpoint(id: endpointID) else {
            probeStates[endpointID] = .unreachable
            return .unreachable
        }
        if let probe = probes[endpointID] { return await probe.value }
        let version = revision
        probeStates[endpointID] = .checking
        let probe = Task {
            let state = await check(endpoint)
            guard revision == version, !Task.isCancelled else { return ProxyProbeState.unreachable }
            probes[endpointID] = nil
            probeStates[endpointID] = state
            return state
        }
        probes[endpointID] = probe
        return await probe.value
    }

    private func check(_ endpoint: ProxyEndpoint) async -> ProxyProbeState {
        #if DEBUG
            if let fixtureProbe { return await fixtureProbe(endpoint) }
        #endif
        return await Self.checkTCPReachability(host: endpoint.host, port: endpoint.port)
    }

    /// Checks whether a proxy endpoint accepts a TCP connection within 2.5 seconds.
    ///
    /// - Parameters:
    ///   - host: Proxy hostname or IP literal.
    ///   - port: Proxy TCP port.
    /// - Returns: `.reachable(milliseconds:)` or `.unreachable`.
    @concurrent static func checkTCPReachability(host: String, port: UInt16) async -> ProxyProbeState {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return .unreachable }
        let start = ContinuousClock.now
        let parameters = NWParameters.tcp
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        return await withTaskGroup(of: ProxyProbeState.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    let gate = ResumeOnce()
                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            if gate.take() {
                                let elapsed = ContinuousClock.now - start
                                let ms = Int(
                                    elapsed.components.seconds * 1000
                                        + elapsed.components.attoseconds / 1_000_000_000_000_000)
                                connection.cancel()
                                continuation.resume(returning: .reachable(milliseconds: max(1, ms)))
                            }
                        case .failed:
                            if gate.take() {
                                connection.cancel()
                                continuation.resume(returning: .unreachable)
                            }
                        case .cancelled:
                            if gate.take() {
                                continuation.resume(returning: .unreachable)
                            }
                        case .setup, .preparing, .waiting:
                            break
                        @unknown default:
                            break
                        }
                    }
                    connection.start(queue: .global(qos: .userInitiated))
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(2500))
                connection.cancel()
                return .unreachable
            }
            let first = await group.next() ?? .unreachable
            group.cancelAll()
            connection.cancel()
            return first
        }
    }

    private func commit(_ proposed: ProxyConfigurationSet) async -> Bool {
        guard ready, !busy, !lockedOut, proposed.isValid else { return false }
        busy = true
        defer { busy = false }
        do {
            try await store?.save(proposed)
            configuration = proposed
            saveFailed = false
            notifyChange()
            return true
        } catch {
            saveFailed = true
            return false
        }
    }

    private func notifyChange() {
        revision &+= 1
        for probe in probes.values { probe.cancel() }
        probes.removeAll()
        probeStates.removeAll()
        for handler in Array(observers.values) { handler() }
    }

    /// Resolves the endpoint credentials for one approved transport snapshot.
    func currentCredentials() -> [UUID: ProxyCredential] {
        var map: [UUID: ProxyCredential] = [:]
        for endpoint in configuration.endpoints {
            guard let credID = endpoint.credentialID else { continue }
            if let value = credentials?.credential(for: credID) ?? memoryCredentials[credID] {
                map[endpoint.id] = value
            }
        }
        return map
    }

    private func saveCredential(_ credential: ProxyCredential, for id: UUID) throws {
        if let credentials {
            try credentials.save(credential, for: id)
        } else {
            memoryCredentials[id] = credential
        }
    }

    private func removeCredential(for id: UUID) {
        credentials?.remove(for: id)
        memoryCredentials[id] = nil
    }
}

/// Lock-free one-shot latch guaranteeing checked continuations resume exactly once.
private nonisolated final class ResumeOnce: Sendable {
    private let resumed = Atomic<Bool>(false)

    func take() -> Bool {
        resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged
    }
}
