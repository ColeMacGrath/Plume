import Foundation

/// A static IPv4 or IPv6 address or CIDR network range, evaluated purely locally with zero DNS lookups.
nonisolated struct IPRange: Codable, Hashable, Sendable {
    /// IP address family and prefix representation.
    nonisolated enum Address: Codable, Hashable, Sendable {
        /// IPv4 network address in host byte order and prefix length `0...32`.
        case v4(network: UInt32, prefix: UInt8)
        /// IPv6 network address split into high and low 64-bit halves and prefix length `0...128`.
        case v6(high: UInt64, low: UInt64, prefix: UInt8)
    }

    /// Canonical normalized CIDR text, e.g. `"192.0.2.0/24"` or `"2001:db8::/32"`.
    let canonical: String
    /// Parsed network address and mask length.
    let address: Address

    /// Parses an IPv4 or IPv6 address or CIDR range without resolving hostnames.
    ///
    /// - Parameter raw: Input such as `"192.0.2.0/24"`, `"198.51.100.5"`, or `"2001:db8::/32"`.
    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, trimmed.utf8.count <= 64 else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let hostPart = ProxyEndpoint.cleanHost(String(parts[0]))
        let prefixString = parts.count == 2 ? String(parts[1]) : nil

        if let ip4 = Self.parseIPv4(hostPart) {
            let prefix: UInt8
            if let prefixString {
                guard !prefixString.isEmpty, prefixString.allSatisfy(\.isNumber),
                    let value = UInt8(prefixString), value <= 32
                else { return nil }
                prefix = value
            } else {
                prefix = 32
            }
            let mask: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - prefix))
            let net = ip4 & mask
            address = .v4(network: net, prefix: prefix)
            canonical = "\(Self.formatIPv4(net))/\(prefix)"
            return
        }

        if let ip6 = Self.parseIPv6(hostPart) {
            let prefix: UInt8
            if let prefixString {
                guard !prefixString.isEmpty, prefixString.allSatisfy(\.isNumber),
                    let value = UInt8(prefixString), value <= 128
                else { return nil }
                prefix = value
            } else {
                prefix = 128
            }
            let masked = Self.maskIPv6(high: ip6.high, low: ip6.low, prefix: prefix)
            if prefix >= 96, let inner = Self.embeddedIPv4(high: masked.high, low: masked.low) {
                address = .v4(network: inner, prefix: prefix - 96)
                canonical = "\(Self.formatIPv4(inner))/\(prefix - 96)"
                return
            }
            address = .v6(high: masked.high, low: masked.low, prefix: prefix)
            canonical = "\(Self.formatIPv6(high: masked.high, low: masked.low))/\(prefix)"
            return
        }

        return nil
    }

    /// Checks whether an IP literal falls inside this range.
    ///
    /// Hostnames return `false` without any DNS lookup. An IPv4 range also covers its addresses written as IPv6, in
    /// the mapped (`::ffff:192.0.2.1`) and NAT64 (`64:ff9b::192.0.2.1`) forms, because both reach the same server.
    ///
    /// - Parameter host: Lowercase host string (IPv4 or IPv6 literal, optional brackets).
    /// - Returns: True only if `host` is an IP literal matching this family and prefix.
    func contains(host: String) -> Bool {
        let clean = ProxyEndpoint.cleanHost(host)
        switch address {
        case .v4(let network, let prefix):
            let written = Self.parseIPv6(clean).flatMap { Self.embeddedIPv4(high: $0.high, low: $0.low) }
            guard let ip4 = Self.parseIPv4(clean) ?? written else { return false }
            let mask: UInt32 = prefix == 0 ? 0 : (UInt32.max << (32 - prefix))
            return (ip4 & mask) == network
        case .v6(let high, let low, let prefix):
            guard let ip6 = Self.parseIPv6(clean) else { return false }
            let masked = Self.maskIPv6(high: ip6.high, low: ip6.low, prefix: prefix)
            return masked.high == high && masked.low == low
        }
    }

    /// Whether this range overlaps loopback (`127.0.0.0/8` or `::1`).
    var containsLoopback: Bool {
        if case .v4(let network, let prefix) = address, prefix >= 8 { return network >> 24 == 127 }
        return contains(host: "127.0.0.1") || contains(host: "::1")
    }

    /// Reads the IPv4 address that a mapped or NAT64 IPv6 address stands for.
    ///
    /// - Parameters:
    ///   - high: Upper half of the IPv6 address.
    ///   - low: Lower half of the IPv6 address.
    /// - Returns: The IPv4 address, or nil for any other IPv6 address.
    static func embeddedIPv4(high: UInt64, low: UInt64) -> UInt32? {
        let mapped = high == 0 && low >> 32 == 0xFFFF
        let translated = high == 0x0064_FF9B_0000_0000 && low >> 32 == 0
        return mapped || translated ? UInt32(truncatingIfNeeded: low) : nil
    }

    /// Strictly parses a dotted-quad decimal IPv4 literal without octal or shorthand forms.
    ///
    /// - Parameter text: Candidate IPv4 string.
    /// - Returns: 32-bit unsigned IPv4 address, or `nil` if invalid.
    static func parseIPv4(_ text: String) -> UInt32? {
        let octets = text.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in octets {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let byte = UInt8(part) else { return nil }
            value = (value << 8) | UInt32(byte)
        }
        return value
    }

    /// Strictly parses an IPv6 literal (with optional `::` compression and optional embedded IPv4 tail).
    ///
    /// - Parameter text: Candidate IPv6 string without brackets.
    /// - Returns: High and low 64-bit halves, or `nil` if invalid.
    static func parseIPv6(_ text: String) -> (high: UInt64, low: UInt64)? {
        guard text.contains(":"), text.utf8.count <= 45, !text.contains("%") else { return nil }
        let compressed = text.components(separatedBy: "::")
        guard compressed.count <= 2 else { return nil }

        func parseGroups(_ segment: String) -> [UInt16]? {
            guard !segment.isEmpty else { return [] }
            let parts = segment.split(separator: ":", omittingEmptySubsequences: false)
            var groups: [UInt16] = []
            for (index, part) in parts.enumerated() {
                if part.contains(".") {
                    guard index == parts.count - 1, let ip4 = parseIPv4(String(part)) else { return nil }
                    groups.append(UInt16(ip4 >> 16))
                    groups.append(UInt16(ip4 & 0xFFFF))
                } else {
                    guard (1...4).contains(part.count),
                        part.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                        let number = UInt16(part, radix: 16)
                    else { return nil }
                    groups.append(number)
                }
            }
            return groups
        }

        guard let head = parseGroups(compressed[0]) else { return nil }
        let tail: [UInt16]
        if compressed.count == 2 {
            guard let parsedTail = parseGroups(compressed[1]) else { return nil }
            tail = parsedTail
        } else {
            tail = []
        }

        let fill = 8 - head.count - tail.count
        if compressed.count == 1 {
            guard fill == 0 else { return nil }
        } else {
            guard fill >= 1 else { return nil }
        }
        let all = head + Array(repeating: UInt16(0), count: fill) + tail
        guard all.count == 8 else { return nil }
        let high =
            (UInt64(all[0]) << 48) | (UInt64(all[1]) << 32) | (UInt64(all[2]) << 16) | UInt64(all[3])
        let low =
            (UInt64(all[4]) << 48) | (UInt64(all[5]) << 32) | (UInt64(all[6]) << 16) | UInt64(all[7])
        return (high, low)
    }

    private static func maskIPv6(high: UInt64, low: UInt64, prefix: UInt8) -> (high: UInt64, low: UInt64) {
        if prefix == 0 { return (0, 0) }
        if prefix < 64 {
            let mask = UInt64.max << (64 - prefix)
            return (high & mask, 0)
        }
        if prefix == 64 { return (high, 0) }
        let lowMask = UInt64.max << (128 - prefix)
        return (high, low & lowMask)
    }

    /// Writes an IPv4 address in dotted decimal form.
    ///
    /// - Parameter ip: The address.
    /// - Returns: Four numbers separated by dots.
    static func formatIPv4(_ ip: UInt32) -> String {
        "\((ip >> 24) & 0xFF).\((ip >> 16) & 0xFF).\((ip >> 8) & 0xFF).\(ip & 0xFF)"
    }

    /// Writes an IPv6 address the way web browsers do in a page’s origin.
    ///
    /// The first longest run of zeros becomes `::` and digits are lowercase. An IPv4 tail stays hexadecimal.
    ///
    /// - Parameters:
    ///   - high: Upper half of the address.
    ///   - low: Lower half of the address.
    /// - Returns: The one accepted spelling, without brackets.
    static func canonicalIPv6(high: UInt64, low: UInt64) -> String {
        let groups = [high, low].flatMap { half in [48, 32, 16, 0].map { UInt16(truncatingIfNeeded: half >> $0) } }
        var longest = 0..<0
        var start = 0
        for index in 0...groups.count where index == groups.count || groups[index] != 0 {
            if index - start > longest.count { longest = start..<index }
            start = index + 1
        }
        func text(_ part: ArraySlice<UInt16>) -> String {
            part.map { String($0, radix: 16) }.joined(separator: ":")
        }
        guard longest.count > 1 else { return text(groups[...]) }
        return text(groups[..<longest.lowerBound]) + "::" + text(groups[longest.upperBound...])
    }

    private static func formatIPv6(high: UInt64, low: UInt64) -> String {
        let groups: [UInt16] = [
            UInt16((high >> 48) & 0xFFFF), UInt16((high >> 32) & 0xFFFF),
            UInt16((high >> 16) & 0xFFFF), UInt16(high & 0xFFFF),
            UInt16((low >> 48) & 0xFFFF), UInt16((low >> 32) & 0xFFFF),
            UInt16((low >> 16) & 0xFFFF), UInt16(low & 0xFFFF),
        ]
        return groups.map { String($0, radix: 16) }.joined(separator: ":")
    }
}

/// How a proxy rule matches destination hosts, IP ranges, or URL paths.
nonisolated enum ProxyRuleKind: Codable, Hashable, Sendable {
    /// Exact ASCII domain and all of its subdomains (`corp.example` covers `a.corp.example`).
    case domain(String)
    /// Single-label segment token (`.internal` matches `internal.example`, `api.internal.example`, `app.internal`).
    case token(String)
    /// Wildcard glob inside a hostname (`*-pa.example.com`).
    case hostGlob(String)
    /// URL subpath on a specific domain (and its subdomains) or across any host when `host` is `nil`.
    case subpath(host: String?, path: String)
    /// Static IPv4 or IPv6 address or CIDR range.
    case cidr(IPRange)

    /// Short human-readable kind name for rule badges and accessibility labels.
    var label: String {
        switch self {
        case .domain: "Domain"
        case .token: "Token"
        case .hostGlob: "Host glob"
        case .subpath: "URL path"
        case .cidr: "IP range"
        }
    }

    /// Relative precedence weight so more specific rules beat broader ones deterministically.
    var specificity: Int {
        switch self {
        case .cidr: 5
        case .subpath(let host, _): host != nil ? 4 : 1
        case .domain: 3
        case .hostGlob: 2
        case .token: 1
        }
    }
}

/// Routing action taken when a proxy rule matches a request.
nonisolated enum ProxyRuleAction: Codable, Hashable, Sendable {
    /// Force traffic through the referenced proxy server with fail-closed kill switch.
    case proxy(UUID)
    /// Explicitly allow a direct connection without a proxy.
    case direct
    /// Explicitly block all traffic locally without leaving the device.
    case block
}

/// One user-configured routing rule matching domains, tokens, globs, subpaths, or IP ranges.
nonisolated struct ProxyRule: Identifiable, Codable, Hashable, Sendable {
    /// Stable identity for SwiftUI lists and edits.
    let id: UUID
    /// Canonical normalized pattern text shown to the user.
    let pattern: String
    /// Parsed matching semantics for this pattern.
    let kind: ProxyRuleKind
    /// Routing action applied when matched.
    var action: ProxyRuleAction
    /// Whether this rule participates in routing.
    var enabled: Bool

    /// Creates a rule from a validated pattern and kind.
    ///
    /// - Parameters:
    ///   - id: Stable identifier.
    ///   - pattern: Normalized pattern text.
    ///   - kind: Parsed matching kind.
    ///   - action: Proxy, direct, or block action.
    ///   - enabled: Whether the rule is active.
    init(
        id: UUID = UUID(),
        pattern: String,
        kind: ProxyRuleKind,
        action: ProxyRuleAction,
        enabled: Bool = true
    ) {
        self.id = id
        self.pattern = pattern
        self.kind = kind
        self.action = action
        self.enabled = enabled
    }

    /// Creates a rule by parsing raw user text (domain, URL, token, glob, subpath, or CIDR).
    ///
    /// - Parameters:
    ///   - rawPattern: User-entered rule string.
    ///   - action: Action to apply when matched.
    ///   - enabled: Whether the rule starts enabled.
    init?(rawPattern: String, action: ProxyRuleAction, enabled: Bool = true) {
        guard let parsed = ProxyPatternParser.parseSingle(rawPattern) else { return nil }
        self.init(pattern: parsed.pattern, kind: parsed.kind, action: action, enabled: enabled)
    }

    /// Which hosts this rule covers when Plume chooses a route, or nil when it never chooses one.
    ///
    /// Neither engine can send one path of a website somewhere else. Chromium even hides the path of an encrypted
    /// address from its proxy script. A path that needs a proxy therefore takes its whole website along. Blocked
    /// paths are enforced on their own, and a path can’t open a direct route for its website.
    var routed: ProxyRuleKind? {
        guard case .subpath(let host, _) = kind else { return kind }
        guard case .proxy = action else { return nil }
        guard let host else { return kind }
        return host.contains(".") ? .domain(host) : .token(host)
    }

    /// Whether this rule names a path but moves its whole website to a proxy.
    var widensPath: Bool {
        if case .subpath = kind, case .proxy = action { return true }
        return false
    }

    /// Whether this rule blocks one path rather than a whole host.
    var blocksPath: Bool {
        if case .subpath = kind { return action == .block }
        return false
    }

    /// Whether a request to a host can’t be judged before its path is known.
    ///
    /// - Parameter host: Normalized destination host.
    /// - Returns: True for a blocked path there, and for a path that uses a proxy on every website.
    func dependsOnPath(on host: String) -> Bool {
        guard enabled, case .subpath(let required, _) = kind else { return false }
        guard let required else { return action != .direct }
        return blocksPath && matches(host: host, path: "/", kind: .token(required))
    }

    /// Whether this rule comes before another one of the same scope.
    ///
    /// - Parameter other: The rule to compare with.
    /// - Returns: True when this rule is more specific.
    func precedes(_ other: ProxyRule) -> Bool {
        (kind.specificity, pattern.count) > (other.kind.specificity, other.pattern.count)
    }

    /// Whether this rule chooses the route of an address.
    ///
    /// - Parameters:
    ///   - host: Normalized destination host.
    ///   - path: Lowercase URL path. It only matters for a path rule that names no website.
    /// - Returns: True when enabled and matched.
    func routes(host: String, path: String) -> Bool {
        routed.map { matches(host: host, path: path, kind: $0) } ?? false
    }

    /// Evaluates whether this rule matches a destination URL.
    ///
    /// - Parameter url: Candidate web or socket URL.
    /// - Returns: True if enabled and matched by host, IP range, or path.
    func matches(url: URL) -> Bool {
        guard enabled, let rawHost = url.host() else { return false }
        let host = ProxyEndpoint.cleanHost(rawHost)
        let path = url.path().isEmpty ? "/" : url.path().lowercased()
        return matches(host: host, path: path)
    }

    /// Evaluates whether this rule matches a normalized lowercase host and lowercase path.
    ///
    /// - Parameters:
    ///   - host: Normalized ASCII hostname or IP literal (no brackets, no trailing dot).
    ///   - path: Lowercase URL path beginning with `/`.
    /// - Returns: True when enabled and matched.
    func matches(host: String, path: String) -> Bool { matches(host: host, path: path, kind: kind) }

    private func matches(host: String, path: String, kind: ProxyRuleKind) -> Bool {
        guard enabled, !host.isEmpty else { return false }
        switch kind {
        case .domain(let domain):
            return Self.hostMatchesDomain(host, domain: domain)
        case .token(let token):
            return ".\(host).".contains(".\(token).")
        case .hostGlob(let glob):
            return Self.globMatches(host, pattern: glob)
        case .subpath(let requiredHost, let subpath):
            let hostMatches: Bool
            if let requiredHost {
                hostMatches =
                    Self.hostMatchesDomain(host, domain: requiredHost)
                    || ".\(host).".contains(".\(requiredHost).")
            } else {
                hostMatches = true
            }
            return hostMatches && Self.plain(path).contains(Self.plain(subpath))
        case .cidr(let range):
            return range.contains(host: host)
        }
    }

    /// Resolves percent escapes once, as a server does, so `/%61dmin` can’t pass for a different path than `/admin`.
    ///
    /// - Parameter path: A URL path or the path of a rule.
    /// - Returns: The lowercase path without escapes.
    static func plain(_ path: String) -> String {
        guard path.utf8.contains(UInt8(ascii: "%")) else { return path }
        var bytes: [UInt8] = []
        var rest = Array(path.utf8)[...]
        while let byte = rest.popFirst() {
            if byte == UInt8(ascii: "%"), let high = rest.first.flatMap(hex),
                let low = rest.dropFirst().first.flatMap(hex)
            {
                bytes.append(high << 4 | low)
                rest = rest.dropFirst(2)
            } else {
                bytes.append(byte)
            }
        }
        return String(decoding: bytes, as: UTF8.self).lowercased()
    }

    private static func hex(_ byte: UInt8) -> UInt8? {
        Character(UnicodeScalar(byte)).hexDigitValue.map { UInt8($0) }
    }

    /// Exact or dot-bounded subdomain match (`a.corp.example` matches `corp.example`; `mycorp.example` does not).
    ///
    /// - Parameters:
    ///   - host: Normalized destination host.
    ///   - domain: Normalized rule domain.
    /// - Returns: True on exact or subdomain match.
    static func hostMatchesDomain(_ host: String, domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// Matches a hostname against a glob containing `*` (zero or more chars) and `?` (one char).
    ///
    /// Uses a linear-time iterative matcher to avoid catastrophic backtracking on adversarial patterns.
    ///
    /// - Parameters:
    ///   - text: Normalized lowercase host.
    ///   - pattern: Normalized lowercase glob.
    /// - Returns: True if the entire host matches the glob.
    static func globMatches(_ text: String, pattern: String) -> Bool {
        let s = Array(text)
        let p = Array(pattern)
        var si = 0
        var pi = 0
        var starIndex: Int?
        var matchIndex = 0
        while si < s.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == s[si]) {
                si += 1
                pi += 1
            } else if pi < p.count && p[pi] == "*" {
                starIndex = pi
                matchIndex = si
                pi += 1
            } else if let star = starIndex {
                pi = star + 1
                matchIndex += 1
                si = matchIndex
            } else {
                return false
            }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}

/// Parses individual and bulk proxy rules from URLs, domains, tokens, globs, subpaths, and CIDRs.
nonisolated enum ProxyPatternParser {
    /// Result of parsing a bulk text paste containing one or many rules.
    nonisolated struct BulkResult: Equatable, Sendable {
        /// Deduplicated valid rules in input order.
        let accepted: [(pattern: String, kind: ProxyRuleKind)]
        /// Unrecognized or rejected entries reported back to the user.
        let rejected: [String]

        static func == (lhs: BulkResult, rhs: BulkResult) -> Bool {
            lhs.rejected == rhs.rejected && lhs.accepted.count == rhs.accepted.count
                && zip(lhs.accepted, rhs.accepted).allSatisfy {
                    $0.pattern == $1.pattern && $0.kind == $1.kind
                }
        }
    }

    /// Splits a multi-entry string (commas, whitespace, newlines, JSON arrays, comments) and validates every entry.
    ///
    /// - Parameter text: Raw text pasted or typed by the user.
    /// - Returns: Valid parsed entries and any rejected items.
    static func parseBulk(_ text: String) -> BulkResult {
        guard text.utf8.count <= 65_536 else { return BulkResult(accepted: [], rejected: ["Input too large"]) }
        var accepted: [(pattern: String, kind: ProxyRuleKind)] = []
        var rejected: [String] = []
        var seen = Set<String>()

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let withoutComment: Substring
            if let hash = rawLine.firstIndex(of: "#") {
                withoutComment = rawLine[..<hash]
            } else {
                withoutComment = rawLine
            }
            let separators = CharacterSet(charactersIn: ", \t[]();")
            for token in String(withoutComment).components(separatedBy: separators) {
                let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n"))
                guard !cleaned.isEmpty else { continue }
                if let parsed = parseSingle(cleaned) {
                    if seen.insert(parsed.pattern).inserted {
                        accepted.append(parsed)
                    }
                } else {
                    rejected.append(cleaned)
                }
            }
        }
        return BulkResult(accepted: accepted, rejected: rejected)
    }

    /// Parses one entry into a normalized pattern and rule kind.
    ///
    /// Supports:
    /// - IPv4/IPv6 addresses and CIDR ranges (`192.0.2.0/24`, `2001:db8::/32`)
    /// - Full URLs (`https://portal.example/admin`, `https://git.example/org/repo.git`)
    /// - SCP-style Git remotes (`git@example.com:org/repo.git`)
    /// - Multi-label domains and wildcard domains (`corp.example`, `*.corp.example`)
    /// - Segment tokens (`.internal`)
    /// - Host globs (`*-pa.example.com`)
    /// - URL subpaths (`portal.example/admin` or `/internal-api`)
    ///
    /// - Parameter raw: Single entry string.
    /// - Returns: Normalized pattern and parsed kind, or `nil` if invalid.
    static func parseSingle(_ raw: String) -> (pattern: String, kind: ProxyRuleKind)? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'[]();")).lowercased()
        guard !cleaned.isEmpty, cleaned.utf8.count <= 512,
            cleaned.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        else { return nil }

        // 1. Static IP or CIDR range (no scheme, no path other than /prefix).
        if !cleaned.contains("://"), !cleaned.contains("@"), let range = IPRange(cleaned) {
            return (range.canonical, .cidr(range))
        }

        // 2. Host glob containing a wildcard inside a DNS label (e.g. `*-pa.example.com`).
        if let glob = parseHostGlob(cleaned) {
            return (glob, .hostGlob(glob))
        }

        // 3. Pure subpath (e.g. `/admin/api`).
        if cleaned.hasPrefix("/") {
            guard cleaned.count > 1, !cleaned.contains(where: \.isWhitespace) else { return nil }
            return (cleaned, .subpath(host: nil, path: cleaned))
        }

        // 4. Extract host and optional subpath from URL, SCP remote, domain, or token.
        let host = extractHost(from: cleaned)
        let isGitRepo = cleaned.hasSuffix(".git")
        let subpath = isGitRepo ? nil : extractSubpath(from: cleaned)

        // If host is an IP literal inside a URL (e.g. `https://192.0.2.5/path`), convert to /32 or /128 CIDR.
        if !host.isEmpty, let range = IPRange(host) {
            return (range.canonical, .cidr(range))
        }

        if let subpath, subpath != "/" {
            if isValidDomain(host) {
                return ("\(host)\(subpath)", .subpath(host: host, path: subpath))
            }
            if isValidToken(host) {
                return (".\(host)\(subpath)", .subpath(host: host, path: subpath))
            }
            return nil
        }

        if isValidDomain(host) {
            return (host, .domain(host))
        }

        // Segment token: explicit leading dot `.internal` (prevents bare words from becoming wildcards).
        if cleaned.hasPrefix("."), isValidToken(host) {
            return (".\(host)", .token(host))
        }

        return nil
    }

    /// Validates a host glob containing at least one wildcard inside a label (not just leading `*.`).
    private static func parseHostGlob(_ text: String) -> String? {
        guard !text.contains("/"), !text.contains(":"), !text.contains("@") else { return nil }
        var rest = text
        if rest.hasPrefix("*.") { rest = String(rest.dropFirst(2)) }
        guard rest.contains("*") || rest.contains("?") else { return nil }
        guard text.contains("."),
            text.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "*" || $0 == "?" || $0 == "." || $0 == "-")
            }),
            let lastLabel = text.split(separator: ".").last,
            lastLabel.contains(where: \.isLetter),
            !text.contains(".."), !text.hasPrefix("."), !text.hasSuffix(".")
        else { return nil }
        return text
    }

    private static func extractHost(from raw: String) -> String {
        var s = raw
        if let schemeEnd = s.range(of: "://") {
            s = String(s[schemeEnd.upperBound...])
        }
        // SCP-style git remote: `user@host:org/repo.git` (colon before any slash).
        if let at = s.firstIndex(of: "@"), let colon = s[at...].firstIndex(of: ":") {
            let beforeColon = s[..<colon]
            if !beforeColon.contains("/") {
                s = String(s[s.index(after: at)..<colon])
            } else {
                s = stripAuthority(s)
            }
        } else {
            s = stripAuthority(s)
        }
        if s.hasPrefix("*.") { s = String(s.dropFirst(2)) }
        if s.hasPrefix("*") { s = String(s.dropFirst()) }
        if s.hasPrefix(".") { s = String(s.dropFirst()) }
        if s.hasSuffix("*") { s = String(s.dropLast()) }
        if s.hasSuffix(".") { s = String(s.dropLast()) }
        return s
    }

    private static func stripAuthority(_ raw: String) -> String {
        var s = raw
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if s.hasPrefix("["), let close = s.firstIndex(of: "]") {
            return String(s[s.index(after: s.startIndex)..<close])
        }
        if let cut = s.firstIndex(where: { $0 == ":" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<cut])
        }
        return s
    }

    private static func extractSubpath(from raw: String) -> String? {
        if raw.hasPrefix("/") { return raw }
        var rest = raw
        if let schemeEnd = rest.range(of: "://") {
            rest = String(rest[schemeEnd.upperBound...])
        } else if let at = rest.firstIndex(of: "@"), let colon = rest[at...].firstIndex(of: ":"),
            !rest[..<colon].contains("/")
        {
            return nil
        }
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        var path = String(rest[slash...])
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = String(path[..<cut])
        }
        return path.count > 1 ? path : nil
    }

    /// Multi-label ASCII DNS domain (`corp.example`, `a.b.corp.example`).
    static func isValidDomain(_ host: String) -> Bool {
        guard host.contains("."), host.utf8.count <= ProxyEndpoint.maxHostBytes else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard (1...63).contains(label.count),
                let first = label.first, let last = label.last,
                first.isASCII && (first.isLetter || first.isNumber),
                last.isASCII && (last.isLetter || last.isNumber),
                label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            else { return false }
        }
        guard let tld = labels.last, let first = tld.first, first.isASCII && first.isLetter else { return false }
        return true
    }

    /// Single-label segment token (`internal` from `.internal`).
    static func isValidToken(_ token: String) -> Bool {
        guard (2...63).contains(token.count),
            let first = token.first, let last = token.last,
            first.isASCII && (first.isLetter || first.isNumber),
            last.isASCII && (last.isLetter || last.isNumber),
            token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
            token.contains(where: \.isLetter)
        else { return false }
        return true
    }
}
