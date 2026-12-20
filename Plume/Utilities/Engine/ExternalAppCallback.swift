import Foundation

/// An OAuth code request started by an incoming HTTPS app link, held only in the receiving tab.
nonisolated struct ExternalAppCallback: Sendable {
    /// The exact HTTPS authority that initiated the authorization request.
    let authority: String
    /// The registered custom scheme and endpoint from the original redirect URI.
    let endpoint: URL
    private let state: String
    private let expires: ContinuousClock.Instant

    /// Recognizes a bounded code authorization request with one explicit redirect and state.
    ///
    /// - Parameters:
    ///   - address: The original incoming HTTPS address, before link cleaning.
    ///   - now: The start of the ten-minute authorization window.
    init?(_ address: WebAddress, now: ContinuousClock.Instant = .now) {
        guard address.url.scheme == "https",
            let items = URLComponents(url: address.url, resolvingAgainstBaseURL: false)?.queryItems,
            Self.value("response_type", in: items) == "code", let state = Self.value("state", in: items),
            Self.validValue(state, minimum: 16), let redirect = Self.value("redirect_uri", in: items),
            let endpoint = URL(string: redirect, encodingInvalidCharacters: false), Self.validEndpoint(endpoint)
        else { return nil }
        authority = address.url.port == 443 ? String(address.authority.dropLast(4)) : address.authority
        self.endpoint = endpoint
        self.state = state
        expires = now + .seconds(600)
    }

    /// Rechecks the request after link cleaning or changing to the chosen ordinary space.
    /// - Parameters:
    ///   - address: The checked HTTPS destination about to open in its new tab.
    ///   - now: The current monotonic time.
    /// - Returns: True only for the same live authorization transaction.
    func authorizes(_ address: WebAddress, now: ContinuousClock.Instant = .now) -> Bool {
        guard now < expires, let candidate = Self(address, now: now) else { return false }
        return candidate.authority == authority && candidate.endpoint == endpoint && candidate.state == state
    }

    /// Checks one exact code return without interpreting its contents or permitting additional commands.
    ///
    /// - Parameters:
    ///   - url: The proposed custom scheme destination.
    ///   - source: The currently verified initiating HTTPS authority.
    ///   - now: The current monotonic time.
    /// - Returns: Whether the original code transaction is still eligible for a consent question.
    func matches(_ url: URL, source: String, now: ContinuousClock.Instant = .now) -> Bool {
        guard now < expires, source == authority, url.baseURL == nil,
            url.absoluteString.utf8.count <= WebAddress.limit,
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = parts.queryItems,
            items.count == 2, let code = Self.value("code", in: items), Self.validValue(code, minimum: 1),
            Self.value("state", in: items) == state
        else { return false }
        parts.query = nil
        return parts.url?.absoluteString == endpoint.absoluteString
    }

    private static func value(_ name: String, in items: [URLQueryItem]) -> String? {
        let matches = items.filter { $0.name == name }
        return matches.count == 1 ? matches.first?.value : nil
    }

    private static func validValue(_ value: String, minimum: Int) -> Bool {
        (minimum...2048).contains(value.utf8.count)
            && value.unicodeScalars.allSatisfy {
                (0x21...0x7e).contains($0.value)
            }
    }

    private static func validEndpoint(_ url: URL) -> Bool {
        guard url.baseURL == nil, url.absoluteString.utf8.count <= 512,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = parts.scheme, scheme == scheme.lowercased(), scheme.utf8.count >= 3,
            !["http", "https", "file", "data", "about", "javascript", "blob", "mailto", "tel", "sms", "ssh", "ftp"]
                .contains(scheme),
            !scheme.hasPrefix("apple"), !scheme.hasPrefix("x-apple"),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil,
            parts.query == nil, parts.fragment == nil, !url.absoluteString.contains("%"),
            !url.absoluteString.contains("\\")
        else { return false }
        let path = parts.path.split(separator: "/")
        let allowed = [
            "auth", "oauth", "oauth2", "callback", "auth-callback", "oauth-callback", "signin-callback",
            "login-callback", "did-authenticate",
        ]
        let segments = [host] + path.map(String.init)
        guard parts.path.isEmpty || parts.path == "/" + path.joined(separator: "/"),
            segments.allSatisfy({ segment in
                !segment.isEmpty && segment != "." && segment != ".."
                    && segment.allSatisfy {
                        $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0))
                    }
            }), let last = segments.last, allowed.contains(last.lowercased())
        else { return false }
        return url.absoluteString == "\(scheme)://\(host)\(parts.path)"
    }
}
