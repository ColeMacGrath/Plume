import Foundation
import Network
import Observation

/// App-wide consent and cancellation.
///
/// Never share request results between pages or private windows.
@Observable final class SafeBrowsing {
    /// Settings and Chromium use the same authorization state.
    static let shared = SafeBrowsing()
    /// Mirrors the ordinary choice in private windows.
    ///
    /// The first connection still requires a user-supplied key.
    var enabled = SafeBrowsing.saved.read() {
        didSet {
            Self.saved.write(enabled)
            invalidate()
        }
    }
    /// Whether an individual credential is available, independent of server acceptance.
    private(set) var connected = false
    /// Serializes changes in Settings.
    private(set) var saving = false
    /// A storage error never falls back to an unprotected file.
    private(set) var failed = false
    private static let saved = SealedSwitch(key: "chromium.safeBrowsing", safe: true, defaults: .standard)
    private var revision = 0
    @ObservationIgnored private var requests: [UUID: Task<Result<ThreatLookup.Answer, ThreatLookup.Failure>, Never>] =
        [:]
    private var loaded = false
    /// The most lookups under way at once for the whole app.
    static let limit = 16
    /// Sends one lookup.
    typealias Fetch =
        @Sendable (Set<Data>, [ProxyConfiguration]) async -> Result<
            ThreatLookup.Answer, ThreatLookup.Failure
        >
    private let fetch: Fetch

    /// Creates the service.
    ///
    /// - Parameter fetch: Sends a lookup. Tests supply an offline one.
    init(fetch: @escaping Fetch = { await ThreatLookup.fetch($0, via: $1) }) { self.fetch = fetch }

    private func invalidate() {
        revision &+= 1
        for task in requests.values { task.cancel() }
        requests.removeAll()
    }

    /// Loads availability without revealing the stored credential to the view.
    func prepare() async {
        guard !loaded, !saving else { return }
        let version = revision
        let present = await BrowsingKey.shared.read() != nil
        guard version == revision, !saving else { return }
        connected = present
        loaded = true
    }

    /// Replaces or forgets this user's key and cancels outstanding lookups.
    /// - Parameter value: Explicitly submitted input, or nil for removal.
    func change(_ value: String?) async {
        guard !saving else { return }
        saving = true
        invalidate()
        failed = !(await BrowsingKey.shared.replace(value))
        saving = false
        loaded = false
        await prepare()
    }

    /// Match the destination's proxy requirements and the service's own route.
    ///
    /// Never use a debugging intercept.
    /// - Returns: A single enforced proxy, an empty direct route, or nil to withhold the lookup.
    static func route(page: URL, service: URL, controller: ProxyController, space: UUID?) -> [ProxyConfiguration]? {
        guard controller.ready, !controller.busy, !controller.lockedOut, !controller.saveFailed,
            controller.configuration.permits(.safeBrowsing, in: space)
        else { return nil }
        var selected: ProxyEndpoint?
        for url in [page, service] {
            switch controller.decision(for: url, spaceID: space) {
            case .direct: continue
            case .blocked, .localIntercept: return nil
            case .proxy(let endpoint, _):
                guard selected == nil || selected?.id == endpoint.id else { return nil }
                selected = endpoint
            }
        }
        guard let endpoint = selected else { return [] }
        let credentials = controller.currentCredentials(for: space)[endpoint.id]
        guard endpoint.credentialID == nil || credentials != nil,
            let proxy = ProxyNetworkConfig.makeConfiguration(
                for: endpoint, allowFailover: false, credential: credentials)
        else { return nil }
        return [proxy]
    }

    /// A cache belongs to exactly one live Chromium page and one consent generation.
    final class Cache {
        /// Last failure for this page, cleared on a new attempt.
        fileprivate(set) var failure: ThreatLookup.Failure = .pending
        fileprivate var generation = -1
        fileprivate var policy: UInt64?
        fileprivate var items: [Data: ThreatLookup.Answer] = [:]
    }

    /// Checks a public main document before CEF dispatches the request.
    /// - Returns: True for a matching threat, false for a checked nonmatch and nil for no coverage.
    func threat(_ url: URL, bridge: WebKitProxyBridge, cache: Cache) async -> Bool? {
        cache.failure = .pending
        guard enabled, !saving else { return nil }
        let controller = bridge.controller
        let policy = controller.revision
        let version = revision
        await prepare()
        guard connected else { cache.failure = .missingKey; return nil }
        func current() -> Bool {
            enabled && revision == version && !Task.isCancelled && controller.revision == policy
        }
        guard current() else { return nil }
        let hashes = ThreatLookup.hashes(url)
        guard !hashes.isEmpty else { cache.failure = .unsupported; return nil }
        if cache.generation != version || cache.policy != policy {
            cache.policy = policy
            cache.items.removeAll()
            cache.generation = version
        }
        var prefixes = Set<Data>()
        for hash in hashes {
            let prefix = Data(hash.prefix(4))
            if let hit = cache.items[prefix], hit.expires > .now {
                if hit.matches.contains(hash) { return true }
            } else {
                prefixes.insert(prefix)
            }
        }
        guard !prefixes.isEmpty else { return false }
        guard let service = ThreatLookup.destination(prefixes),
            let route = Self.route(page: url, service: service, controller: controller, space: bridge.spaceID)
        else { cache.failure = .withheld; return nil }
        // Many pages can open at once. A later one waits its turn, because skipping its check would let it through.
        while requests.count >= Self.limit, let running = requests.values.first {
            _ = await running.value
            guard current() else { return nil }
        }
        let ticket = UUID()
        let query = Task { [weak self, prefixes, fetch] in
            let result = await fetch(prefixes, route)
            // Gone before anyone waiting for it continues, so its place is free.
            self?.requests.removeValue(forKey: ticket)
            return result
        }
        requests[ticket] = query
        let observer = controller.addObserver { query.cancel() }
        defer { controller.removeObserver(observer) }
        let result = await withTaskCancellationHandler {
            await query.value
        } onCancel: {
            query.cancel()
        }
        guard !query.isCancelled, current() else { return nil }
        let answer: ThreatLookup.Answer
        switch result {
        case .success(let reply): answer = reply
        case .failure(let failure): cache.failure = failure; return nil
        }
        if cache.items.count + prefixes.count > 256 { cache.items.removeAll() }
        for prefix in prefixes { cache.items[prefix] = answer }
        return !answer.matches.isDisjoint(with: hashes)
    }
}
