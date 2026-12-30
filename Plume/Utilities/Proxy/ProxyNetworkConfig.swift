import Foundation
import Network

/// Credentials retrieved from the Keychain for a single proxy endpoint.
nonisolated struct ProxyCredential: Equatable, Sendable {
    /// Proxy authentication username.
    let username: String
    /// Proxy authentication password.
    let password: String
}

/// Pure translation layer from ``ProxyRuleEngine`` to Apple `Network.ProxyConfiguration`,
/// WebKit subresource kill-switch rule JSON, and Chromium/CEF PAC + preference descriptors.
nonisolated enum ProxyNetworkConfig {
    /// Names of this Mac that a setting can list.
    ///
    /// The rest of `127.0.0.0/8` is added when a page needs it.
    static let loopback = ["localhost", "127.0.0.1", "::1"]

    /// Local discard sink (`127.0.0.1:9`) with `allowFailover = false` used to fail closed immediately.
    ///
    /// Port 9 (RFC 863 Discard) has no listener on macOS; connecting fails immediately with `ECONNREFUSED`
    /// without sending a single packet off the machine.
    static func closedSinkConfiguration(
        matchDomains: [String] = [],
        excludedDomains: [String] = []
    ) -> ProxyConfiguration {
        var config = ProxyConfiguration.nowhere
        config.matchDomains = matchDomains
        config.excludedDomains = excludedDomains
        return config
    }

    /// Builds a single `Network.ProxyConfiguration` for a validated endpoint.
    ///
    /// - Parameters:
    ///   - endpoint: Proxy server definition.
    ///   - allowFailover: Must always be `false` for forced rules; `true` only for optional local debugging intercept.
    ///   - matchDomains: Domain suffixes matched by this proxy, or empty for all domains.
    ///   - excludedDomains: Domains excluded from this proxy configuration.
    ///   - credential: Optional Keychain credentials for proxy authentication.
    /// - Returns: Configured `ProxyConfiguration`, or `nil` if the endpoint port is invalid.
    static func makeConfiguration(
        for endpoint: ProxyEndpoint,
        allowFailover: Bool,
        matchDomains: [String] = [],
        excludedDomains: [String] = [],
        credential: ProxyCredential? = nil
    ) -> ProxyConfiguration? {
        guard endpoint.isValid, let port = NWEndpoint.Port(rawValue: endpoint.port) else { return nil }
        let nwEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(endpoint.host), port: port)
        var config: ProxyConfiguration
        switch endpoint.scheme {
        case .http:
            config = ProxyConfiguration(httpCONNECTProxy: nwEndpoint, tlsOptions: nil)
        case .https:
            let tls = NWProtocolTLS.Options()
            config = ProxyConfiguration(httpCONNECTProxy: nwEndpoint, tlsOptions: tls)
        case .socks5:
            config = ProxyConfiguration(socksv5Proxy: nwEndpoint)
        }
        config.allowFailover = allowFailover
        config.matchDomains = matchDomains
        config.excludedDomains = excludedDomains
        if let credential {
            config.applyCredential(username: credential.username, password: credential.password)
        }
        return config
    }

    /// Where a domain’s traffic goes.
    private enum Route: Hashable {
        case proxy(UUID)
        case closed
        case direct
    }

    /// Groups domain rules so that every group can be tried before the broader domains around it.
    ///
    /// The system uses the first setting that matches a host. Rules arrive with the deciding one first, so a domain
    /// inside one that already has a rule is left out.
    ///
    /// - Parameters:
    ///   - rules: Rules in the order they apply.
    ///   - route: Turns an action into a route.
    /// - Returns: Domains by route, from the innermost group outwards.
    private static func layers(
        _ rules: [ProxyRule], route: (ProxyRuleAction) -> Route
    ) -> [[Route: Set<String>]] {
        var result: [[Route: Set<String>]] = []
        var routes: Set<String> = []
        // For each parent of a listed domain, the outermost group used below it, by route.
        var below: [String: [Route: Int]] = [:]
        for rule in rules {
            guard case .domain(let domain) = rule.routed else { continue }
            let parents = Self.parents(of: domain)
            guard !routes.contains(domain), routes.isDisjoint(with: parents) else { continue }
            routes.insert(domain)
            let target = route(rule.action)
            let layer = (below[domain] ?? [:]).map { $0.key == target ? $0.value : $0.value + 1 }.max() ?? 0
            while result.count <= layer { result.append([:]) }
            result[layer][target, default: []].insert(domain)
            for parent in parents { below[parent, default: [:]][target] = max(below[parent]?[target] ?? 0, layer) }
        }
        return result
    }

    private static func parents(of domain: String) -> [String] {
        let labels = domain.split(separator: ".")
        return labels.indices.dropFirst().map { labels[$0...].joined(separator: ".") }
    }

    /// Compiles `[Network.ProxyConfiguration]` for a `WKWebsiteDataStore` or `URLSessionConfiguration`.
    ///
    /// Guarantees:
    /// - Storage lockout fails closed for every host (`127.0.0.1:9`, `allowFailover = false`, zero exclusions).
    /// - Manual kill switch fails closed for every non-loopback host (`allowFailover = false`).
    /// - Every forced proxy rule and every `.allTraffic` space uses `allowFailover = false`.
    /// - Explicit `.block` rules and rules pointing to missing endpoints route to the closed sink (`allowFailover = false`).
    /// - Dynamically promoted hosts (matched by token, host glob, CIDR, or subpath before navigation) receive
    ///   exact `matchDomains` entries with `allowFailover = false`.
    /// - A host matches one setting only, the one for its most specific domain, whatever order the servers have.
    /// - Optional local intercept proxy is appended only for non-forced traffic with `allowFailover = true`.
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    ///   - promotedHosts: Exact hosts dynamically promoted per endpoint ID before navigation.
    ///   - directHosts: Exact hosts that rules let past the space’s default proxy.
    ///   - credentials: Keychain credentials keyed by endpoint ID.
    /// - Returns: Ordered proxy configurations for Apple's Network framework.
    static func configurations(
        engine: ProxyRuleEngine,
        spaceID: UUID?,
        promotedHosts: [UUID: Set<String>] = [:],
        directHosts: Set<String> = [],
        credentials: [UUID: ProxyCredential] = [:]
    ) -> [ProxyConfiguration] {
        let cfg = engine.configuration
        if engine.lockedOut {
            return [closedSinkConfiguration()]
        }
        if cfg.manualKillSwitch {
            return [closedSinkConfiguration(excludedDomains: loopback)]
        }

        let space = cfg.spaceConfig(for: spaceID)
        var groups = layers(engine.routingRules(for: spaceID)) { action in
            switch action {
            case .proxy(let id): cfg.endpoint(id: id) == nil ? .closed : .proxy(id)
            case .block: .closed
            case .direct: .direct
            }
        }
        // Opened hosts already passed every rule, so they come first.
        let opened = promotedHosts.filter { !$0.value.isEmpty }.map { id, hosts in
            [(cfg.endpoint(id: id) == nil ? Route.closed : .proxy(id)): hosts]
        }
        groups.insert(contentsOf: opened, at: 0)

        func setting(_ route: Route, matching domains: [String], excluding excluded: [String]) -> ProxyConfiguration {
            if case .proxy(let id) = route, let endpoint = cfg.endpoint(id: id),
                let value = makeConfiguration(
                    for: endpoint, allowFailover: false, matchDomains: domains, excludedDomains: excluded,
                    credential: credentials[id])
            {
                return value
            }
            return closedSinkConfiguration(matchDomains: domains, excludedDomains: excluded)
        }

        // When a server refuses a connection, the system tries the next setting that matches, even without failover.
        // So each setting leaves out every domain inside its own that has another route.
        let listed = groups.enumerated().flatMap { index, group in
            group.flatMap { route, domains in
                domains.map { (index: index, route: route, domain: $0, parents: parents(of: $0)) }
            }
        }
        var result: [ProxyConfiguration] = []
        for (index, group) in groups.enumerated() {
            let routes = group.keys.filter { $0 != .direct }
            // Blocked domains first, then the servers in the person’s order.
            let sorted = [Route.closed] + cfg.endpoints.map { .proxy($0.id) }
            for route in sorted where routes.contains(route) {
                let domains = group[route] ?? []
                let excluded = listed.filter { item in
                    item.route != route
                        && (item.parents.contains(where: domains.contains)
                            || item.index < index && domains.contains(item.domain))
                }.map(\.domain)
                result.append(setting(route, matching: domains.sorted(), excluding: Set(excluded).sorted()))
            }
        }

        // Space-wide All Traffic mode fails closed if the default endpoint is missing or invalid.
        if space.mode == .allTraffic {
            let route: Route = space.defaultEndpointID.map { .proxy($0) } ?? .closed
            let others = Set(listed.filter { $0.route != route }.map(\.domain))
            let excluded = others.union(space.directDomains).union(directHosts)
            result.append(setting(route, matching: [], excluding: excluded.sorted()))
        } else if let local = cfg.endpoint(id: cfg.localInterceptEndpointID),
            // Optional local intercept proxy for non-forced traffic only (may fail over to DIRECT when closed).
            let value = makeConfiguration(
                for: local, allowFailover: true,
                excludedDomains: Set(listed.map(\.domain)).union(loopback).sorted(),
                credential: credentials[local.id])
        {
            result.append(value)
        }
        return result
    }

    /// Reads excluded domains directly from the underlying `nw_proxy_config_t`.
    ///
    /// Workaround for a macOS 27.3 `Network.ProxyConfiguration.excludedDomains` getter bug that returns `[]`
    /// even after assigning `excludedDomains`. Remove once `ProxyConfiguration.excludedDomains` reads back values.
    ///
    /// - Parameter config: Apple `ProxyConfiguration` to inspect.
    /// - Returns: Excluded domain strings stored on the underlying `nw_proxy_config_t`.
    static func excludedDomains(of config: ProxyConfiguration) -> [String] {
        var domains: [String] = []
        // Safe: `nw_proxy_config_enumerate_excluded_domains` is NW_NOESCAPE and borrows each NUL-terminated C string.
        unsafe nw_proxy_config_enumerate_excluded_domains(config._nw) { pointer in
            domains.append(unsafe String(cString: pointer))
        }
        return domains
    }

    /// Generates a WebKit `WKContentRuleList` JSON document that blocks subresources matching
    /// non-domain rules (tokens, host globs, CIDRs, subpaths, or full kill-switch lockout)
    /// so unseen subresources can never leak directly around `matchDomains`.
    ///
    /// The last matching entry wins in WebKit, so rules are written from the weakest to the deciding one. Blocked
    /// paths come at the very end and nothing waives them.
    ///
    /// Returns `nil` when no content-blocker rules are needed (e.g. direct mode with no active rules,
    /// or all-traffic mode where `proxyConfigurations` already captures 100% of subresources).
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning space identifier.
    ///   - promotedHosts: Hosts already protected in `proxyConfigurations` with `allowFailover = false`, by endpoint.
    /// - Returns: Validated WebKit content rule list JSON string, or `nil` if empty.
    static func subresourceBlockListJSON(
        engine: ProxyRuleEngine,
        spaceID: UUID?,
        promotedHosts: [UUID: Set<String>] = [:]
    ) -> String? {
        var entries: [[String: Any]] = []
        func block(_ filter: String) {
            entries.append(["trigger": ["url-filter": filter], "action": ["type": "block"]])
        }
        // An exception only matters after something it can waive.
        func allow(_ filter: String) {
            guard !entries.isEmpty else { return }
            entries.append(["trigger": ["url-filter": filter], "action": ["type": "ignore-previous-rules"]])
        }

        // Neighboring rules for the same proxy share one group of exceptions after the last of them. An exception
        // waives everything before it, so repeating the hosts after each rule would change nothing.
        var waiting: UUID?
        func exemptHosts() {
            guard let id = waiting else { return }
            waiting = nil
            // Exempt only an actual request to an exact protected host.
            for host in (promotedHosts[id] ?? []).sorted() {
                allow("^[a-z]+://\(escapeRegex(host.contains(":") ? "[\(host)]" : host))\(end)")
            }
        }

        if engine.lockedOut || engine.configuration.manualKillSwitch {
            block("^[a-z]+://")
            if !engine.lockedOut {
                for host in [#"([^/@:]*\.)?localhost"#, #"127\.[0-9]+\.[0-9]+\.[0-9]+"#, #"\[::1\]"#] {
                    allow("^[a-z]+://\(host)\(end)")
                }
            }
        } else {
            let cfg = engine.configuration
            let space = cfg.spaceConfig(for: spaceID)
            for rule in engine.routingRules(for: spaceID).reversed() {
                guard let kind = rule.routed else { continue }
                if waiting.map({ rule.action != .proxy($0) }) == true { exemptHosts() }
                switch rule.action {
                case .direct:
                    filters(kind, exact: true).forEach(allow)
                case .proxy(let id) where cfg.endpoint(id: id) != nil:
                    if case .domain = kind {
                        exemptHosts()
                        filters(kind, exact: true).forEach(allow)
                    } else if space.mode == .allTraffic && space.defaultEndpointID == id {
                        exemptHosts()
                        // The default proxy already covers whatever this rule matches.
                        filters(kind, exact: true).forEach(allow)
                    } else {
                        filters(kind, exact: false).forEach(block)
                        waiting = id
                    }
                case .proxy, .block:
                    filters(kind, exact: false).forEach(block)
                }
            }
            exemptHosts()
            for rule in engine.blockedPaths(for: spaceID) { filters(rule.kind, exact: false).forEach(block) }
        }
        guard !entries.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Ends an exact host.
    ///
    /// Without it, `localhost:1@example.com` would pass for this Mac.
    private static let end = "(:[0-9]+)?/"

    /// Converts a rule kind into WebKit-compatible `url-filter` regular expressions.
    ///
    /// WebKit content blockers support a restricted POSIX/ASCII regex subset without `|` alternation or `{m,n}` counts.
    ///
    /// - Parameters:
    ///   - kind: What the rule covers.
    ///   - exact: True for an exception, which must never match more than the rule. False for a block, which also
    ///     covers addresses that carry a user name.
    /// - Returns: One or more expressions, any of which can match.
    private static func filters(_ kind: ProxyRuleKind, exact: Bool) -> [String] {
        let user = exact ? "" : "([^/]*@)?"
        let parent = exact ? "([^/@:]*\\.)?" : "([^/]*[.@])?"
        let end = exact ? Self.end : "[:/]"
        switch kind {
        case .domain(let domain):
            return ["^[a-z]+://\(parent)\(escapeRegex(domain))\(end)"]
        case .token(let token):
            let escaped = escapeRegex(token)
            let rest = exact ? "\\.[^/@:]*\(end)" : "\\."
            return ["^[a-z]+://\(parent)\(escaped)\(rest)", "^[a-z]+://\(parent)\(escaped)\(end)"]
        case .hostGlob(let glob):
            return ["^[a-z]+://\(user)\(escapeGlobToRegex(glob))\(end)"]
        case .subpath(let host, let path):
            let escapedPath = escapeRegex(ProxyRule.plain(path))
            guard let host else { return ["^[a-z]+://[^/]+[^?#]*\(escapedPath)"] }
            let site = "^[a-z]+://\(parent)\(escapeRegex(host))(\\.[^/:?#]+)*(:[0-9]+)?(/[^?#]*)?"
            // WebKit can’t resolve escapes. Letters, digits and dots never need one, so an escaped one is a disguise.
            let disguises = ["%[46][1-9a-f]", "%[57][0-9a]", "%5f", "%7e", "%3[0-9]", "%2[de]"]
            return [site + escapedPath] + disguises.map { site + "[^?#]*" + $0 }
        case .cidr(let range):
            return addressFilters(range).map { "^[a-z]+://\(user)\($0)\(end)" }
        }
    }

    private static func escapeRegex(_ literal: String) -> String {
        let special = Set(#"\.^$*+?()[]{}|"#)
        var out = ""
        for ch in literal {
            if special.contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    private static func escapeGlobToRegex(_ glob: String) -> String {
        glob.map { character in
            switch character {
            case "*": "[^/:@]*"
            case "?": "[^/:@]"
            default: escapeRegex(String(character))
            }
        }.joined()
    }

    /// Produces WebKit-safe expressions for the addresses in a range (no `|` or `{m,n}`).
    ///
    /// IPv4 ranges are exact. An IPv6 range is exact up to its first group of zeros, because WebKit shortens those in
    /// a way that depends on the rest of the address. From there it covers more than asked, never less.
    private static func addressFilters(_ range: IPRange) -> [String] {
        switch range.address {
        case .v4(let net, let prefix):
            let octets = (0..<4).map { index -> [String] in
                let shift = 24 - 8 * UInt32(index)
                let low = Int(net >> shift & 0xFF)
                let free = min(8, max(0, 8 * (index + 1) - Int(prefix)))
                return decimals(low...(low + (1 << free) - 1))
            }
            let plain = octets.dropFirst().reduce(octets[0]) { stems, next in
                stems.flatMap { stem in next.map { stem + "\\." + $0 } }
            }
            return plain + mappedFilters(net, prefix: prefix)
        case .v6(let high, let low, let prefix):
            var stem = "\\["
            for index in 0..<8 {
                let half = index < 4 ? high : low
                let group = Int(half >> (48 - 16 * UInt64(index % 4)) & 0xFFFF)
                let fixed = Int(prefix) - 16 * index
                guard fixed > 0, group >= 0x1000 || (fixed >= 16 && group != 0) else { break }
                let text = String(group, radix: 16)
                guard fixed < 16 else {
                    stem += text + (index == 7 ? "" : ":")
                    continue
                }
                let digits = text.prefix(fixed / 4)
                let next = fixed % 4 == 0 ? "" : hexClass(group >> (12 - fixed / 4 * 4) & 0xF, free: 4 - fixed % 4)
                return [stem + digits + next + "[0-9a-f:]*\\]"]
            }
            return [stem + "[0-9a-f:]*\\]"]
        }
    }

    /// Covers an IPv4 range written as a mapped IPv6 address, which WebKit shows as `[::ffff:c000:201]`.
    private static func mappedFilters(_ net: UInt32, prefix: UInt8) -> [String] {
        func group(_ value: UInt32, fixed: Int) -> String {
            guard fixed > 0 else { return "[0-9a-f]+" }
            let text = String(value, radix: 16)
            // Leading zeros disappear, so only a full first digit can be compared.
            guard fixed < 16 else { return text }
            guard value >= 0x1000 else { return "[0-9a-f]+" }
            let digits = fixed / 4
            let next = fixed % 4 == 0 ? "" : hexClass(Int(value) >> (12 - digits * 4) & 0xF, free: 4 - fixed % 4)
            let rest = String(repeating: "[0-9a-f]", count: 4 - digits - (next.isEmpty ? 0 : 1))
            return text.prefix(digits) + next + rest
        }
        let first = group(net >> 16, fixed: Int(prefix))
        return ["\\[::ffff:\(first):\(group(net & 0xFFFF, fixed: Int(prefix) - 16))\\]"]
    }

    private static func hexClass(_ value: Int, free: Int) -> String {
        "[" + (value..<(value + (1 << free))).map { String($0, radix: 16) }.joined() + "]"
    }

    /// Writes a range of numbers up to 255 as expressions that share their leading digits.
    private static func decimals(_ range: ClosedRange<Int>) -> [String] {
        if range == 0...255 { return ["[0-9]+"] }
        let tens = Dictionary(grouping: range) { $0 / 10 }.sorted { $0.key < $1.key }
        return tens.map { ten, values in
            let last = values.map { $0 % 10 }
            let digit = last.count == 1 ? "\(last[0])" : "[\(last[0])-\(last[last.count - 1])]"
            return (ten == 0 ? "" : "\(ten)") + digit
        }
    }
}
