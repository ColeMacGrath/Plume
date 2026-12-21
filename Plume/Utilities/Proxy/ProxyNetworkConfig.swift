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

    /// Compiles `[Network.ProxyConfiguration]` for a `WKWebsiteDataStore` or `URLSessionConfiguration`.
    ///
    /// Guarantees:
    /// - Storage lockout fails closed for every host (`127.0.0.1:9`, `allowFailover = false`, zero exclusions).
    /// - Manual kill switch fails closed for every non-loopback host (`allowFailover = false`).
    /// - Every forced proxy rule and every `.allTraffic` space uses `allowFailover = false`.
    /// - Explicit `.block` rules and rules pointing to missing endpoints route to the closed sink (`allowFailover = false`).
    /// - Dynamically promoted hosts (matched by token, host glob, CIDR, or subpath before navigation) receive
    ///   exact `matchDomains` entries with `allowFailover = false`.
    /// - Optional local intercept proxy is appended only for non-forced traffic with `allowFailover = true`.
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning ordinary space identifier, or `nil` for private/isolated sessions.
    ///   - promotedHosts: Exact hosts dynamically promoted per endpoint ID before navigation.
    ///   - credentials: Keychain credentials keyed by endpoint ID.
    /// - Returns: Ordered proxy configurations for Apple's Network framework.
    static func configurations(
        engine: ProxyRuleEngine,
        spaceID: UUID?,
        promotedHosts: [UUID: Set<String>] = [:],
        credentials: [UUID: ProxyCredential] = [:]
    ) -> [ProxyConfiguration] {
        let cfg = engine.configuration
        if engine.lockedOut {
            return [closedSinkConfiguration()]
        }
        if cfg.manualKillSwitch {
            return [closedSinkConfiguration(excludedDomains: ["localhost", "127.0.0.1", "::1"])]
        }

        let space = cfg.spaceConfig(for: spaceID)
        let loopbackExclusions = ["localhost", "127.0.0.1", "::1"]

        var groupedDomains: [UUID: Set<String>] = [:]
        var blockedDomains = Set<String>()
        var explicitDirectDomains = Set<String>()

        func collect(from rules: [ProxyRule]) {
            for rule in rules where rule.enabled {
                let candidateDomain: String?
                switch rule.kind {
                case .domain(let domain):
                    candidateDomain = domain
                case .subpath:
                    // A path exception must never turn into a domain-wide direct connection.
                    candidateDomain = nil
                case .token, .hostGlob, .cidr:
                    candidateDomain = nil
                }
                guard let domain = candidateDomain else { continue }
                switch rule.action {
                case .proxy(let endpointID):
                    if cfg.endpoint(id: endpointID) != nil {
                        groupedDomains[endpointID, default: []].insert(domain)
                    } else {
                        blockedDomains.insert(domain)
                    }
                case .block:
                    blockedDomains.insert(domain)
                case .direct:
                    explicitDirectDomains.insert(domain)
                }
            }
        }

        // Global rules take precedence over space rules; direct overrides only apply if not globally forced.
        collect(from: cfg.globalRules)
        let globallyForced = Set(groupedDomains.values.flatMap { $0 }).union(blockedDomains)
        if space.mode != .direct {
            let previousDirect = explicitDirectDomains
            collect(from: space.rules)
            explicitDirectDomains = previousDirect.union(
                explicitDirectDomains.subtracting(globallyForced)
            )
        }

        // Merge dynamically promoted hosts (for token/glob/CIDR/subpath navigations).
        for (endpointID, hosts) in promotedHosts {
            if cfg.endpoint(id: endpointID) != nil {
                groupedDomains[endpointID, default: []].formUnion(hosts)
            } else {
                blockedDomains.formUnion(hosts)
            }
        }

        // A direct exclusion covers a whole subtree. Drop it if it intersects a protected domain.
        let protected = Set(groupedDomains.values.flatMap { $0 }).union(blockedDomains)
        explicitDirectDomains = explicitDirectDomains.filter { domain in
            !protected.contains { forced in
                ProxyRule.hostMatchesDomain(domain, domain: forced)
                    || ProxyRule.hostMatchesDomain(forced, domain: domain)
            }
        }
        var result: [ProxyConfiguration] = []

        // 1. Fail-closed sink for explicitly blocked or broken-endpoint domains.
        if !blockedDomains.isEmpty {
            result.append(
                closedSinkConfiguration(
                    matchDomains: blockedDomains.sorted(),
                    excludedDomains: []
                )
            )
        }

        // 2. Forced per-endpoint domain rules (always allowFailover = false).
        for endpoint in cfg.endpoints {
            guard let domains = groupedDomains[endpoint.id], !domains.isEmpty else { continue }
            if space.mode == .allTraffic && space.defaultEndpointID == endpoint.id {
                continue
            }
            let excluded = explicitDirectDomains.sorted()
            if let proxyConfig = makeConfiguration(
                for: endpoint,
                allowFailover: false,
                matchDomains: domains.sorted(),
                excludedDomains: excluded,
                credential: credentials[endpoint.id]
            ) {
                result.append(proxyConfig)
            } else {
                result.append(closedSinkConfiguration(matchDomains: domains.sorted(), excludedDomains: []))
            }
        }

        // 3. Space-wide All Traffic mode (fail closed if default endpoint is missing or invalid).
        if space.mode == .allTraffic {
            var excluded = Set<String>()
            if space.bypassLocalhost { excluded.formUnion(loopbackExclusions) }
            excluded.formUnion(explicitDirectDomains)
            for (endpointID, domains) in groupedDomains where endpointID != space.defaultEndpointID {
                excluded.formUnion(domains)
            }
            excluded.formUnion(blockedDomains)
            if let endpoint = cfg.endpoint(id: space.defaultEndpointID),
                let proxyConfig = makeConfiguration(
                    for: endpoint,
                    allowFailover: false,
                    matchDomains: [],
                    excludedDomains: excluded.sorted(),
                    credential: credentials[endpoint.id]
                )
            {
                result.append(proxyConfig)
            } else {
                result.append(closedSinkConfiguration(excludedDomains: excluded.sorted()))
            }
            return result
        }

        // 4. Optional local intercept proxy for non-forced traffic only (may fail over to DIRECT when closed).
        if let local = cfg.endpoint(id: cfg.localInterceptEndpointID) {
            var excluded = Set(loopbackExclusions)
            excluded.formUnion(blockedDomains)
            for domains in groupedDomains.values { excluded.formUnion(domains) }
            if let localConfig = makeConfiguration(
                for: local,
                allowFailover: true,
                matchDomains: [],
                excludedDomains: excluded.sorted(),
                credential: credentials[local.id]
            ) {
                result.append(localConfig)
            }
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
    /// Returns `nil` when no content-blocker rules are needed (e.g. direct mode with no active rules,
    /// or all-traffic mode where `proxyConfigurations` already captures 100% of subresources).
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning space identifier.
    ///   - promotedHosts: Hosts already protected in `proxyConfigurations` with `allowFailover = false`.
    /// - Returns: Validated WebKit content rule list JSON string, or `nil` if empty.
    static func subresourceBlockListJSON(
        engine: ProxyRuleEngine,
        spaceID: UUID?,
        promotedHosts: Set<String> = []
    ) -> String? {
        if engine.lockedOut {
            return #"[{"trigger":{"url-filter":"^[a-z]+://"},"action":{"type":"block"}}]"#
        }
        if engine.configuration.manualKillSwitch {
            return #"""
                [{"trigger":{"url-filter":"^[a-z]+://"},"action":{"type":"block"}},
                 {"trigger":{"url-filter":"^[a-z]+://localhost[:/]"},"action":{"type":"ignore-previous-rules"}},
                 {"trigger":{"url-filter":"^[a-z]+://127\\.0\\.0\\.1[:/]"},"action":{"type":"ignore-previous-rules"}},
                 {"trigger":{"url-filter":"^[a-z]+://\\[::1\\][:/]"},"action":{"type":"ignore-previous-rules"}}]
                """#
        }

        let cfg = engine.configuration
        let space = cfg.spaceConfig(for: spaceID)
        var rulesToInspect = cfg.globalRules.filter(\.enabled)
        if space.mode != .direct {
            rulesToInspect.append(contentsOf: space.rules.filter(\.enabled))
        }

        var entries: [[String: Any]] = []
        var unconditional: [[String: Any]] = []

        for rule in rulesToInspect {
            let needsBlock: Bool
            switch rule.action {
            case .block:
                needsBlock = true
            case .proxy(let endpointID):
                // In all-traffic mode targeting the same endpoint, proxyConfigurations covers all subresources.
                if space.mode == .allTraffic && space.defaultEndpointID == endpointID
                    && cfg.endpoint(id: endpointID) != nil
                {
                    needsBlock = false
                } else if cfg.endpoint(id: endpointID) == nil {
                    needsBlock = true
                } else {
                    switch rule.kind {
                    case .domain:
                        needsBlock = false
                    case .token, .hostGlob, .cidr, .subpath:
                        needsBlock = true
                    }
                }
            case .direct:
                needsBlock = false
            }
            guard needsBlock else { continue }
            for filter in urlFilterRegexes(for: rule.kind) {
                let entry: [String: Any] = ["trigger": ["url-filter": filter], "action": ["type": "block"]]
                if case .proxy(let id) = rule.action, cfg.endpoint(id: id) != nil {
                    entries.append(entry)
                } else {
                    unconditional.append(entry)
                }
            }
        }

        // WebKit's unless-domain matches the top document. Exempt only an actual request
        // to an exact protected host, before appending blocks that can never be waived.
        if !entries.isEmpty {
            for host in promotedHosts.sorted() {
                let authority = host.contains(":") ? "[\(host)]" : host
                entries.append([
                    "trigger": ["url-filter": "^[a-z]+://\(escapeRegex(authority))[:/]"],
                    "action": ["type": "ignore-previous-rules"],
                ])
            }
        }
        entries.append(contentsOf: unconditional)
        guard !entries.isEmpty,
            let data = try? JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys]),
            let json = String(data: data, encoding: .utf8)
        else { return nil }
        return json
    }

    /// Converts a rule kind into WebKit-compatible `url-filter` regular expressions.
    ///
    /// WebKit content blockers support a restricted POSIX/ASCII regex subset without `|` alternation or `{m,n}` counts.
    private static func urlFilterRegexes(for kind: ProxyRuleKind) -> [String] {
        switch kind {
        case .domain(let domain):
            let escaped = escapeRegex(domain)
            return [
                "^[a-z]+://([^/]+\\.)?\(escaped)[:/]",
                "^[a-z]+://([^/]+\\.)?\(escaped)$",
            ]
        case .token(let token):
            let escaped = escapeRegex(token)
            return [
                "^[a-z]+://([^/]*\\.)?\(escaped)\\.",
                "^[a-z]+://([^/]*\\.)?\(escaped)[:/]",
                "^[a-z]+://([^/]*\\.)?\(escaped)$",
            ]
        case .hostGlob(let glob):
            let escaped = escapeGlobToRegex(glob)
            return [
                "^[a-z]+://\(escaped)[:/]",
                "^[a-z]+://\(escaped)$",
            ]
        case .subpath(let host, let path):
            let escapedPath = escapeRegex(path)
            if let host {
                let escapedHost = escapeRegex(host)
                return ["^[a-z]+://([^/]+\\.)?\(escapedHost)(\\.[^/:?#]+)*(:[0-9]+)?(/[^?#]*)?\(escapedPath)"]
            }
            return ["^[a-z]+://[^/]+[^?#]*\(escapedPath)"]
        case .cidr(let range):
            return cidrFilterRegexes(range)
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
        let special = Set(#"\.^$+()[]{}|"#)
        var out = ""
        for ch in glob {
            if ch == "*" {
                out.append("[^/:]*")
            } else if ch == "?" {
                out.append("[^/:]")
            } else {
                if special.contains(ch) { out.append("\\") }
                out.append(ch)
            }
        }
        return out
    }

    /// Produces WebKit-safe IP-literal regexes (no `|` or `{m,n}`) when blocking unseen CIDR subresources.
    private static func cidrFilterRegexes(_ range: IPRange) -> [String] {
        switch range.address {
        case .v4(let net, let prefix):
            let a = (net >> 24) & 0xFF
            let b = (net >> 16) & 0xFF
            let c = (net >> 8) & 0xFF
            let d = net & 0xFF
            let stem: String
            switch prefix {
            case 32:
                stem = "\(a)\\.\(b)\\.\(c)\\.\(d)"
            case 24...31:
                stem = "\(a)\\.\(b)\\.\(c)\\.[0-9]+"
            case 16...23:
                stem = "\(a)\\.\(b)\\.[0-9]+\\.[0-9]+"
            case 8...15:
                stem = "\(a)\\.[0-9]+\\.[0-9]+\\.[0-9]+"
            default:
                stem = "[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+"
            }
            return ["^[a-z]+://\(stem)[:/]", "^[a-z]+://\(stem)$"]
        case .v6(let high, _, let prefix):
            if prefix >= 16 {
                let firstGroup = String((high >> 48) & 0xFFFF, radix: 16)
                return ["^[a-z]+://\\[\(firstGroup):[0-9a-f:]+\\]"]
            }
            return ["^[a-z]+://\\[[0-9a-f:]+\\]"]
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
    /// - Returns: Complete PAC JavaScript source.
    static func script(engine: ProxyRuleEngine, spaceID: UUID?) -> String {
        if engine.lockedOut {
            return """
                // Plume fail-closed PAC (storage unavailable)
                function FindProxyForURL(url, host) { return "\(closedDirective)"; }
                """
        }

        let cfg = engine.configuration
        let octet = "(?:0|[1-9][0-9]?|1[0-9]{2}|2[0-4][0-9]|25[0-5])"
        let loopback = #"/^127(?:\.\#(octet)){3}$/"#
        if cfg.manualKillSwitch {
            return """
                // Plume fail-closed PAC (manual kill switch armed)
                function FindProxyForURL(url, host) {
                    host = (host || "").toLowerCase();
                    if (host == "localhost" || host == "::1" || host == "[::1]" || \(loopback).test(host) || /\\.localhost$/.test(host)) return "DIRECT";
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

        func encodeRules(_ rules: [ProxyRule]) -> String {
            let sorted = rules.filter(\.enabled).sorted {
                if $0.kind.specificity != $1.kind.specificity { return $0.kind.specificity > $1.kind.specificity }
                return $0.pattern.count > $1.pattern.count
            }
            var items: [String] = []
            for rule in sorted {
                let target = jsString(directive(for: rule.action))
                switch rule.kind {
                case .domain(let d):
                    items.append("[\"d\",\(jsString(d)),\(target)]")
                case .token(let t):
                    items.append("[\"t\",\(jsString(t)),\(target)]")
                case .hostGlob(let g):
                    items.append("[\"g\",\(jsString(g)),\(target)]")
                case .subpath(let h, let p):
                    items.append("[\"p\",\(jsString(h ?? "*")),\(jsString(p)),\(target)]")
                case .cidr(let range):
                    switch range.address {
                    case .v4(_, let prefix):
                        let netStr = range.canonical.split(separator: "/").first.map(String.init) ?? "0.0.0.0"
                        items.append("[\"c4\",\(jsString(netStr)),\(prefix),\(target)]")
                    case .v6(_, _, let prefix):
                        let netStr = range.canonical.split(separator: "/").first.map(String.init) ?? "::"
                        items.append("[\"c6\",\(jsString(netStr)),\(prefix),\(target)]")
                    }
                }
            }
            return "[\(items.joined(separator: ","))]"
        }

        let globalJS = encodeRules(cfg.globalRules)
        let spaceJS = space.mode == .direct ? "[]" : encodeRules(space.rules)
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
            var globalRules = \(globalJS);
            var spaceRules = \(spaceJS);
            var bypassLocalhost = \(space.bypassLocalhost ? "true" : "false");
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
            function plumeMatchList(rules, host, dottedHost, pathPart) {
                var v4 = plumeIp4(host), v6 = (v4 < 0) ? plumeIp6(host) : null;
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
                    } else if (k == "p") {
                        var sh = r[1], sp = r[2];
                        var hostOk = (sh == "*" || host == sh || dnsDomainIs(host, "." + sh) || dottedHost.indexOf("." + sh + ".") != -1);
                        if (hostOk && pathPart.indexOf(sp) != -1) return r[3];
                    }
                }
                return null;
            }
            function FindProxyForURL(url, host) {
                host = (host || "").toLowerCase().replace(/^\\[/, "").replace(/\\]$/, "");
                url = (url || "").split(/[?#]/, 1)[0].toLowerCase();
                while (host.charAt(host.length - 1) == ".") host = host.substring(0, host.length - 1);
                var schemeIdx = url.indexOf("://");
                var pathPart = "/";
                if (schemeIdx != -1) {
                    var pathStart = url.indexOf("/", schemeIdx + 3);
                    if (pathStart != -1) pathPart = url.substring(pathStart);
                }
                var dottedHost = "." + host + ".";
                var hit = plumeMatchList(globalRules, host, dottedHost, pathPart);
                if (hit) return hit;
                hit = plumeMatchList(spaceRules, host, dottedHost, pathPart);
                if (hit) return hit;
                var isLocal = (host == "localhost" || host == "::1" || \(loopback).test(host) || /\\.localhost$/.test(host) || (host.indexOf(".") == -1 && host.indexOf(":") == -1));
                if (bypassLocalhost && isLocal) return "DIRECT";
                if (!allTraffic && isLocal) return "DIRECT";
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

/// Engine-agnostic Chromium/CEF proxy preference descriptor ready for `CefRequestContext::SetPreference`.
///
/// Forces `pac_mandatory = true` (zero implicit `DIRECT` fallback), disables built-in DNS and DoH,
/// and restricts WebRTC to `disable_non_proxied_udp` whenever proxy enforcement is active.
nonisolated struct ChromiumProxyConfig: Equatable, Sendable {
    /// Chromium `proxy.mode` preference (`"direct"` or `"pac_script"`).
    let mode: String
    /// Base64 data URL carrying the zero-DNS PAC script, or `nil` in direct mode.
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

    /// Builds a Chromium/CEF preference bundle for the supplied policy and space.
    ///
    /// - Parameters:
    ///   - engine: Current proxy rule engine.
    ///   - spaceID: Owning space identifier, or `nil` for private/isolated sessions.
    /// - Returns: Complete Chromium proxy & leak-prevention descriptor.
    static func build(engine: ProxyRuleEngine, spaceID: UUID?) -> Self {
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
            return Self(
                mode: "direct",
                pacDataURL: nil,
                pacMandatory: false,
                webRTCIPHandlingPolicy: "default",
                dnsOverHTTPSMode: "automatic",
                builtInDNSClientEnabled: true,
                blockMode: 0
            )
        }
        let pac = ProxyPACGenerator.script(engine: engine, spaceID: spaceID)
        let encoded = Data(pac.utf8).base64EncodedString()
        return Self(
            mode: "pac_script",
            pacDataURL: "data:application/x-ns-proxy-autoconfig;base64,\(encoded)",
            pacMandatory: true,
            webRTCIPHandlingPolicy: "disable_non_proxied_udp",
            dnsOverHTTPSMode: "off",
            builtInDNSClientEnabled: false,
            blockMode: blockMode
        )
    }
}
