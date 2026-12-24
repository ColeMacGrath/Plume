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
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(integerLiteral: 9)
        )
        var config = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
        config.allowFailover = false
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
                switch rule.action {
                case .direct:
                    filters(kind, exact: true).forEach(allow)
                case .proxy(let id) where cfg.endpoint(id: id) != nil:
                    if case .domain = kind {
                        filters(kind, exact: true).forEach(allow)
                    } else if space.mode == .allTraffic && space.defaultEndpointID == id {
                        // The default proxy already covers whatever this rule matches.
                        filters(kind, exact: true).forEach(allow)
                    } else {
                        filters(kind, exact: false).forEach(block)
                        // Exempt only an actual request to an exact protected host.
                        for host in (promotedHosts[id] ?? []).sorted() {
                            allow("^[a-z]+://\(escapeRegex(host.contains(":") ? "[\(host)]" : host))\(end)")
                        }
                    }
                case .proxy, .block:
                    filters(kind, exact: false).forEach(block)
                }
            }
            for rule in engine.blockedPaths(for: spaceID) { filters(rule.kind, exact: false).forEach(block) }
        }
        guard !entries.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Ends an exact host.
    ///
    /// Without it, `localhost:1@site.example` would pass for this Mac.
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

/// Generates a zero-DNS Proxy Auto-Configuration (PAC) script matching ``ProxyRuleEngine`` semantics
/// for Chromium/CEF (`pac_mandatory: true`) and offline JavaScriptCore verification.
nonisolated enum ProxyPACGenerator {
    /// Closed fail-closed directive pointing to the local discard port with no `DIRECT` fallback.
    static let closedDirective = "PROXY 127.0.0.1:9"

    /// Generates a deterministic, DNS-free `FindProxyForURL(url, host)` script.
    ///
    /// Never calls `dnsResolve`, `isResolvable`, or `isInNet` on hostnames.
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning space identifier, or `nil` for private/isolated sessions.
    ///   - promotedHosts: Hosts whose route depends on a path, by endpoint. Chromium never tells the script a path.
    /// - Returns: Complete PAC JavaScript source.
    static func script(
        engine: ProxyRuleEngine, spaceID: UUID?, promotedHosts: [UUID: Set<String>] = [:]
    ) -> String {
        if engine.lockedOut {
            return """
                // Plume fail-closed PAC (storage unavailable)
                function FindProxyForURL(url, host) { return "\(closedDirective)"; }
                """
        }

        let cfg = engine.configuration
        let octet = "(?:0|[1-9][0-9]?|1[0-9]{2}|2[0-4][0-9]|25[0-5])"
        let loopback = #"/^127(?:\.\#(octet)){3}$/"#
        let isLoopback =
            #"(host == "localhost" || host == "::1" || /^::ffff:7f[0-9a-f]{2}:/.test(host) || \#(loopback).test(host) || /\.localhost$/.test(host))"#
        if cfg.manualKillSwitch {
            return """
                // Plume fail-closed PAC (manual kill switch armed)
                function FindProxyForURL(url, host) {
                    host = (host || "").toLowerCase().replace(/^\\[/, "").replace(/\\]$/, "");
                    if \(isLoopback) return "DIRECT";
                    return "\(closedDirective)";
                }
                """
        }

        let space = cfg.spaceConfig(for: spaceID)

        func directive(for action: ProxyRuleAction) -> String {
            switch action {
            case .proxy(let id):
                return cfg.endpoint(id: id)?.pacDirective ?? closedDirective
            case .direct:
                return "DIRECT"
            case .block:
                return closedDirective
            }
        }

        var items = promotedHosts.sorted { $0.key.uuidString < $1.key.uuidString }.flatMap { id, hosts in
            hosts.sorted().map { "[\"d\",\(jsString($0)),\(jsString(directive(for: .proxy(id))))]" }
        }
        for rule in engine.routingRules(for: spaceID) {
            let target = jsString(directive(for: rule.action))
            switch rule.routed {
            case .domain(let d):
                items.append("[\"d\",\(jsString(d)),\(target)]")
            case .token(let t):
                items.append("[\"t\",\(jsString(t)),\(target)]")
            case .hostGlob(let g):
                items.append("[\"g\",\(jsString(g)),\(target)]")
            case .cidr(let range):
                let network = range.canonical.split(separator: "/").first.map(String.init) ?? ""
                switch range.address {
                case .v4(_, let prefix):
                    items.append("[\"c4\",\(jsString(network)),\(prefix),\(target)]")
                case .v6(_, _, let prefix):
                    items.append("[\"c6\",\(jsString(network)),\(prefix),\(target)]")
                }
            case .subpath, nil:
                // The engine holds these requests back until Plume names the host.
                continue
            }
        }
        let defaultDirective: String
        if space.mode == .allTraffic {
            defaultDirective = cfg.endpoint(id: space.defaultEndpointID)?.pacDirective ?? closedDirective
        } else if let local = cfg.endpoint(id: cfg.localInterceptEndpointID) {
            defaultDirective = local.pacOptionalDirective
        } else {
            defaultDirective = "DIRECT"
        }

        return """
            // Generated by Plume (zero-DNS fail-closed PAC).
            var rules = [\(items.joined(separator: ","))];
            var bypassLocalhost = \(space.bypassLocalhost ? "true" : "false");
            var bypassNames = \(space.allowsLocalNames == true ? "true" : "false");
            var allTraffic = \(space.mode == .allTraffic ? "true" : "false");
            var fallbackRoute = \(jsString(defaultDirective));

            function plumeIp4(h) {
                var m = /^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$/.exec(h);
                if (!m) return -1;
                var a = +m[1], b = +m[2], c = +m[3], d = +m[4];
                if (a > 255 || b > 255 || c > 255 || d > 255) return -1;
                return (a * 16777216) + (b * 65536) + (c * 256) + d;
            }
            function plumeIp6(h) {
                h = h.replace(/^\\[/, "").replace(/\\]$/, "");
                if (h.indexOf(":") == -1 || !/^[0-9a-f:]+$/.test(h)) return null;
                var halves = h.split("::");
                if (halves.length > 2) return null;
                var head = halves[0] ? halves[0].split(":") : [];
                var tail = (halves.length == 2 && halves[1]) ? halves[1].split(":") : [];
                var fill = 8 - head.length - tail.length;
                if ((halves.length == 1 && fill != 0) || fill < 0) return null;
                var g = head.slice(0);
                for (var i = 0; i < fill; i++) g.push("0");
                g = g.concat(tail);
                var out = [];
                for (var j = 0; j < 8; j++) { var v = parseInt(g[j], 16); if (isNaN(v)) return null; out.push(v); }
                return out;
            }
            // Mapped (::ffff:0:0/96) and NAT64 (64:ff9b::/96) addresses reach the IPv4 server they name.
            function plumeInner(g) {
                if (!g || g[2] || g[3] || g[4]) return -1;
                if (!(g[0] == 0 && g[1] == 0 && g[5] == 0xffff) && !(g[0] == 0x64 && g[1] == 0xff9b && g[5] == 0)) return -1;
                return g[6] * 65536 + g[7];
            }
            function plumeMatch(host, dottedHost) {
                var v4 = plumeIp4(host), v6 = (v4 < 0) ? plumeIp6(host) : null;
                if (v4 < 0) v4 = plumeInner(v6);
                for (var i = 0; i < rules.length; i++) {
                    var r = rules[i], k = r[0];
                    if (k == "c4" && v4 >= 0) {
                        var net = plumeIp4(r[1]), div = Math.pow(2, 32 - r[2]);
                        if (r[2] == 0 || Math.floor(v4 / div) == Math.floor(net / div)) return r[3];
                    } else if (k == "c6" && v6) {
                        var net6 = plumeIp6(r[1]), ok = !!net6;
                        for (var b = 0; ok && b < 8; b++) {
                            var bits = Math.max(0, Math.min(16, r[2] - 16 * b));
                            if (bits == 0) break;
                            var d = Math.pow(2, 16 - bits);
                            if (Math.floor(v6[b] / d) != Math.floor(net6[b] / d)) ok = false;
                        }
                        if (ok) return r[3];
                    } else if (k == "d") {
                        if (host == r[1] || dnsDomainIs(host, "." + r[1])) return r[2];
                    } else if (k == "t") {
                        if (dottedHost.indexOf("." + r[1] + ".") != -1) return r[2];
                    } else if (k == "g") {
                        if (shExpMatch(host, r[1])) return r[2];
                    }
                }
                return null;
            }
            function FindProxyForURL(url, host) {
                host = (host || "").toLowerCase().replace(/^\\[/, "").replace(/\\]$/, "");
                while (host.charAt(host.length - 1) == ".") host = host.substring(0, host.length - 1);
                var hit = plumeMatch(host, "." + host + ".");
                if (hit) return hit;
                var isLoopback = \(isLoopback);
                var isName = !isLoopback && (/\\.local$/.test(host) || (host.indexOf(".") == -1 && host.indexOf(":") == -1));
                if (isLoopback && (bypassLocalhost || !allTraffic)) return "DIRECT";
                if (isName && (bypassNames || !allTraffic)) return "DIRECT";
                return fallbackRoute;
            }
            """
    }

    private static func jsString(_ value: String) -> String {
        // JSON quoting handles every control scalar, including composed characters.
        let data = try? JSONEncoder().encode(value)
        return String(decoding: data ?? Data([34, 34]), as: UTF8.self)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}

/// One line of the path rules that Chromium’s engine checks, because its proxy script never sees a path.
nonisolated struct ChromiumPathRule: Hashable, Sendable {
    /// What the engine does with a matching request.
    nonisolated enum Verdict: String, Sendable {
        /// Cancel it.
        case block
        /// Cancel it unless a ``routed`` line covers the host. The path needs a proxy that the script can’t choose.
        case needsRoute
        /// The script already knows where this host and its subdomains go.
        case routed
    }

    /// What the engine does with a matching request.
    let verdict: Verdict
    /// The website, or empty for all of them.
    let host: String
    /// Text that the path contains, or empty for all of them.
    let path: String

    /// The line as the engine reads it.
    ///
    /// No part can contain a line break.
    var line: String { [verdict.rawValue, host, path].joined(separator: "\n") }
}

/// The name and password for one proxy server, as Chromium asks for them.
nonisolated struct ProxyLogin: Equatable, Sendable {
    /// The server’s name or address.
    let host: String
    /// The server’s port.
    let port: UInt16
    /// What to answer.
    let credential: ProxyCredential
}

/// Everything one Chromium profile needs to follow a space’s rules.
nonisolated struct ChromiumPolicy: Equatable, Sendable {
    /// The rules alone.
    ///
    /// A difference here means that open pages may be using the wrong route.
    let rules: ChromiumProxyConfig
    /// The rules together with the hosts that pages have needed so far.
    let config: ChromiumProxyConfig
    /// Passwords for the servers in the rules.
    var logins: [ProxyLogin] = []

    /// The policy of a page that belongs to no space with rules.
    static let empty: Self = {
        let rules = ChromiumProxyConfig.build(engine: ProxyRuleEngine(configuration: .empty), spaceID: nil)
        return Self(rules: rules, config: rules)
    }()
}

/// Engine-agnostic Chromium/CEF proxy preference descriptor ready for `CefRequestContext::SetPreference`.
///
/// Forces `pac_mandatory = true` (zero implicit `DIRECT` fallback), disables built-in DNS and DoH,
/// and restricts WebRTC to `disable_non_proxied_udp` whenever proxy enforcement is active.
nonisolated struct ChromiumProxyConfig: Equatable, Sendable {
    /// Chromium `proxy.mode` preference (`"system"` or `"pac_script"`).
    let mode: String
    /// Base64 data URL carrying the zero-DNS PAC script, or `nil` without rules.
    let pacDataURL: String?
    /// Enforces hard fail-closed behavior so Chromium never silently falls back to `DIRECT`.
    let pacMandatory: Bool
    /// Chromium `webrtc.ip_handling_policy` value (`"disable_non_proxied_udp"` when protected).
    let webRTCIPHandlingPolicy: String
    /// Chromium `dns_over_https.mode` value (`"off"` when protected so DNS never bypasses the proxy).
    let dnsOverHTTPSMode: String
    /// Disables Chromium's built-in async DNS client when protected.
    let builtInDNSClientEnabled: Bool
    /// IO-thread fail-closed block mode (`0` = normal, `1` = manual kill switch, `2` = lockout).
    let blockMode: Int64
    /// Path rules for the engine’s own check.
    var paths: [ChromiumPathRule] = []

    /// Builds a Chromium/CEF preference bundle for the supplied policy and space.
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning space identifier, or `nil` for private/isolated sessions.
    ///   - promotedHosts: Hosts whose route depends on a path, by endpoint.
    /// - Returns: Complete Chromium proxy & leak-prevention descriptor.
    static func build(
        engine: ProxyRuleEngine, spaceID: UUID?, promotedHosts: [UUID: Set<String>] = [:]
    ) -> Self {
        let blockMode: Int64 =
            if engine.lockedOut {
                2
            } else if engine.configuration.manualKillSwitch {
                1
            } else {
                0
            }
        let active = engine.lockedOut || engine.configuration.isActive(for: spaceID)
        guard active else {
            // Without rules of its own Plume follows the Mac’s proxy settings, as WebKit does.
            return Self(
                mode: "system",
                pacDataURL: nil,
                pacMandatory: false,
                webRTCIPHandlingPolicy: "default",
                dnsOverHTTPSMode: "automatic",
                builtInDNSClientEnabled: true,
                blockMode: 0
            )
        }
        let pac = ProxyPACGenerator.script(engine: engine, spaceID: spaceID, promotedHosts: promotedHosts)
        let encoded = Data(pac.utf8).base64EncodedString()
        return Self(
            mode: "pac_script",
            pacDataURL: "data:application/x-ns-proxy-autoconfig;base64,\(encoded)",
            pacMandatory: true,
            webRTCIPHandlingPolicy: "disable_non_proxied_udp",
            dnsOverHTTPSMode: "off",
            builtInDNSClientEnabled: false,
            blockMode: blockMode,
            paths: blockMode == 0 ? paths(engine: engine, spaceID: spaceID, promotedHosts: promotedHosts) : []
        )
    }

    private static func paths(
        engine: ProxyRuleEngine, spaceID: UUID?, promotedHosts: [UUID: Set<String>]
    ) -> [ChromiumPathRule] {
        let cfg = engine.configuration
        let space = cfg.spaceConfig(for: spaceID)
        let rules = engine.routingRules(for: spaceID)
        var lines = engine.blockedPaths(for: spaceID).compactMap { rule -> ChromiumPathRule? in
            guard case .subpath(let host, let path) = rule.kind else { return nil }
            return ChromiumPathRule(verdict: .block, host: host ?? "", path: ProxyRule.plain(path))
        }
        // A path on every website can’t take all of them along. Its requests wait until Plume names the host.
        let held = rules.compactMap { rule -> ChromiumPathRule? in
            guard case .subpath(_, let path) = rule.routed, case .proxy(let id) = rule.action,
                space.mode != .allTraffic || space.defaultEndpointID != id || cfg.endpoint(id: id) == nil
            else { return nil }
            return ChromiumPathRule(verdict: .needsRoute, host: "", path: ProxyRule.plain(path))
        }
        guard !held.isEmpty else { return lines }
        lines += held
        lines += Set(promotedHosts.values.joined()).sorted().map {
            ChromiumPathRule(verdict: .routed, host: $0, path: "")
        }
        lines += rules.compactMap {
            guard case .domain(let domain) = $0.routed else { return nil }
            return ChromiumPathRule(verdict: .routed, host: domain, path: "")
        }
        return lines
    }
}
