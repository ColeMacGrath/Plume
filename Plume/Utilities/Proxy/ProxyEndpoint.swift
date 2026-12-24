import Foundation

/// Transport protocol spoken by a configured proxy server.
nonisolated enum ProxyScheme: String, Codable, Hashable, Sendable, CaseIterable {
    /// Standard HTTP/1.1 CONNECT proxy.
    case http
    /// HTTP CONNECT proxy protected by TLS.
    case https
    /// SOCKSv5 proxy with remote hostname resolution.
    case socks5

    /// Short protocol label displayed in settings and status summaries.
    var label: String {
        switch self {
        case .http: "HTTP"
        case .https: "HTTPS"
        case .socks5: "SOCKS5"
        }
    }

    /// The proxy type keyword used in PAC directives.
    var pacKeyword: String {
        switch self {
        case .http: "PROXY"
        case .https: "HTTPS"
        case .socks5: "SOCKS5"
        }
    }
}

/// A validated proxy server endpoint without embedded credentials.
///
/// Any optional proxy username and password live exclusively in the macOS Keychain under ``credentialID``,
/// never inside this value or exported rules.
nonisolated struct ProxyEndpoint: Identifiable, Codable, Hashable, Sendable {
    /// Maximum UTF-8 byte length for a display label.
    static let maxNameBytes = 80
    /// Maximum UTF-8 byte length for a hostname.
    static let maxHostBytes = 253

    /// Stable identifier referenced by space defaults and proxy rules.
    let id: UUID
    /// Short human-readable label chosen by the user.
    var name: String
    /// Protocol used to reach the proxy server.
    var scheme: ProxyScheme
    /// Normalized lowercase ASCII hostname or IP literal (without brackets for IPv6).
    var host: String
    /// Nonzero TCP port number on the proxy server.
    var port: UInt16
    /// Optional Keychain account identifier for proxy authentication credentials.
    var credentialID: UUID?

    /// Creates a proxy server endpoint with sanitized name and host fields.
    ///
    /// - Parameters:
    ///   - id: Stable identifier for references from rules and spaces.
    ///   - name: Human-readable label shown in settings and indicators.
    ///   - scheme: Proxy transport protocol.
    ///   - host: ASCII domain name, IPv4 address, or IPv6 literal.
    ///   - port: TCP port in `1...65535`.
    ///   - credentialID: Optional Keychain credential reference.
    init(
        id: UUID = UUID(),
        name: String,
        scheme: ProxyScheme = .http,
        host: String,
        port: UInt16,
        credentialID: UUID? = nil
    ) {
        self.id = id
        self.name = Self.cleanName(name)
        self.scheme = scheme
        self.host = Self.cleanHost(host)
        self.port = port
        self.credentialID = credentialID
    }

    /// Whether the endpoint has a safe name, valid host and nonzero port.
    var isValid: Bool {
        !name.isEmpty && name.utf8.count <= Self.maxNameBytes && port > 0 && Self.isValidHost(host)
    }

    /// Formatted `host:port` authority string, bracketing IPv6 literals.
    var displayAddress: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// Single fail-closed PAC proxy directive with no `DIRECT` fallback.
    var pacDirective: String {
        "\(scheme.pacKeyword) \(displayAddress)"
    }

    /// Non-forced PAC directive allowing fallback to `DIRECT` only for local debugging proxies.
    var pacOptionalDirective: String {
        "\(pacDirective); DIRECT"
    }

    /// Removes control characters and trims surrounding whitespace from a display name.
    ///
    /// - Parameter raw: User-entered label text.
    /// - Returns: A bounded single-line display name.
    static func cleanName(_ raw: String) -> String {
        let stripped = String(
            raw.unicodeScalars.filter { scalar in
                !CharacterSet.controlCharacters.contains(scalar)
                    && !CharacterSet.newlines.contains(scalar)
                    && !(0x202A...0x202E).contains(scalar.value)
                    && !(0x2066...0x2069).contains(scalar.value)
            }
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.utf8.count > maxNameBytes else { return stripped }
        var result = ""
        for scalar in stripped.unicodeScalars {
            if result.utf8.count + String(scalar).utf8.count > maxNameBytes { break }
            result.unicodeScalars.append(scalar)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalizes a hostname or bracketed IPv6 literal to lowercase without trailing dots.
    ///
    /// - Parameter raw: Raw host input.
    /// - Returns: Normalized ASCII host text.
    static func cleanHost(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("["), text.hasSuffix("]"), text.count > 2 {
            text = String(text.dropFirst().dropLast())
        }
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Parses a user-entered proxy address such as `127.0.0.1:9090`, `socks5://proxy.example:1080`, or `[::1]:8080`.
    ///
    /// Embedded credentials (`user:pass@host`) are rejected so secrets are never mixed into address strings.
    ///
    /// - Parameters:
    ///   - raw: User input text.
    ///   - defaultScheme: Scheme assumed when omitted.
    /// - Returns: Parsed scheme, normalized host and port, or `nil` if malformed or unsafe.
    static func parse(
        _ raw: String, defaultScheme: ProxyScheme = .http
    ) -> (scheme: ProxyScheme, host: String, port: UInt16)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 512,
            trimmed.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            !trimmed.contains("@")
        else { return nil }

        var scheme = defaultScheme
        var remainder = trimmed
        if let range = remainder.range(of: "://") {
            let prefix = String(remainder[..<range.lowerBound]).lowercased()
            switch prefix {
            case "http": scheme = .http
            case "https": scheme = .https
            case "socks5", "socks5h", "socks": scheme = .socks5
            default: return nil
            }
            remainder = String(remainder[range.upperBound...])
        }
        // Reject paths, queries or fragments on proxy server definitions.
        guard !remainder.contains("/"), !remainder.contains("?"), !remainder.contains("#"),
            !remainder.contains(where: \.isWhitespace)
        else { return nil }

        let hostPart: String
        let portPart: String
        if remainder.hasPrefix("[") {
            guard let close = remainder.firstIndex(of: "]") else { return nil }
            hostPart = String(remainder[remainder.index(after: remainder.startIndex)..<close])
            let afterBracket = remainder[remainder.index(after: close)...]
            guard afterBracket.hasPrefix(":") else { return nil }
            portPart = String(afterBracket.dropFirst())
        } else {
            guard let colon = remainder.lastIndex(of: ":"),
                remainder.firstIndex(of: ":") == colon
            else { return nil }
            hostPart = String(remainder[..<colon])
            portPart = String(remainder[remainder.index(after: colon)...])
        }

        let normalizedHost = cleanHost(hostPart)
        guard isValidHost(normalizedHost),
            !portPart.isEmpty, portPart.allSatisfy(\.isASCII), portPart.allSatisfy(\.isNumber),
            let port = UInt16(portPart), port > 0
        else { return nil }

        return (scheme, normalizedHost, port)
    }

    /// Checks whether a normalized host string is a valid DNS hostname, IPv4 address, or IPv6 address.
    ///
    /// - Parameter host: Lowercase host without brackets.
    /// - Returns: True only for safe, unambiguous hostnames or IP literals.
    static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= maxHostBytes,
            host.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7E })
        else { return false }
        if IPRange.parseIPv4(host) != nil || IPRange.parseIPv6(host) != nil {
            return true
        }
        if host == "localhost" { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        for label in labels {
            guard (1...63).contains(label.count),
                let first = label.first, let last = label.last,
                first.isASCII && (first.isLetter || first.isNumber),
                last.isASCII && (last.isLetter || last.isNumber),
                label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
            else { return false }
        }
        // Reject all-numeric multi-label strings that failed strict IPv4 parsing (ambiguous octal/hex forms).
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return false }
        return true
    }

    /// Checks whether a host refers to the local loopback interface.
    ///
    /// - Parameter host: Normalized lowercase host.
    /// - Returns: True for `localhost`, `*.localhost`, `127.0.0.0/8`, `::1`, and mapped spellings of them.
    static func isLoopbackHost(_ host: String) -> Bool {
        let clean = cleanHost(host)
        if clean == "localhost" || clean.hasSuffix(".localhost") || clean == "::1" {
            return true
        }
        if let ip4 = IPRange.parseIPv4(clean) {
            return (ip4 >> 24) == 127
        }
        if let ip6 = IPRange.parseIPv6(clean) {
            // Mapped addresses stay on this Mac too: ::ffff:127.0.0.0/104.
            return ip6.high == 0 && (ip6.low == 1 || ip6.low >> 24 == 0xFFFF_7F)
        }
        return false
    }

    /// Checks whether a host looks like a device on the local network, such as `nas` or `printer.local`.
    ///
    /// The network decides what such a name reaches, so it says nothing about where the traffic goes.
    ///
    /// - Parameter host: Normalized lowercase host.
    /// - Returns: True for a name without a dot, or one that ends in `.local`.
    static func isLocalName(_ host: String) -> Bool {
        let clean = cleanHost(host)
        guard !clean.isEmpty, !isLoopbackHost(clean) else { return false }
        return clean.hasSuffix(".local") || (!clean.contains(".") && !clean.contains(":"))
    }
}
