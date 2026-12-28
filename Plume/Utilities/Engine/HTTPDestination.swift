import Foundation
import Observation
import Security

/// A direct HTTP request paired with its precise HTTPS attempt, never inferred from a failed secure URL.
nonisolated struct HTTPDestination: Sendable, Equatable {
    /// The approved target, without credentials, query parameters or fragments.
    let plain: URL
    /// The secure address paired with this submission.
    let secure: URL
    /// The exact ASCII host with an explicit port, including port 80.
    let site: String
    private let localDevelopment: Bool
    /// Only a person typing the HTTP scheme and a private IPv4 address can ask before a secure attempt.
    let direct: Bool
    /// Only a directly entered private literal may run an interactive, isolated document.
    let isRouter: Bool

    /// Derives a visit candidate only for a device on the person’s own network or this device.
    ///
    /// Public sites never get one, so an unencrypted page can’t open from the internet. A private address loses its
    /// fragment, which a server never receives and an altered page could read.
    ///
    /// - Parameters:
    ///   - original: The supplied HTTP URL.
    ///   - upgraded: Its already cleaned HTTPS equivalent.
    ///   - typed: Whether this came from an explicit submission in Plume’s own address controls.
    ///   - explicitHTTP: Whether the person supplied the scheme rather than just an address.
    init?(_ original: URL, upgraded: WebAddress, typed: Bool, explicitHTTP: Bool) {
        guard original.scheme?.lowercased() == "http", WebAddress(original) != nil,
            let source = URLComponents(url: original, resolvingAgainstBaseURL: false),
            var parts = URLComponents(url: upgraded.url, resolvingAgainstBaseURL: false),
            parts.scheme == "https", parts.encodedHost?.lowercased() == source.encodedHost?.lowercased(),
            parts.port == (original.port == 80 ? nil : original.port),
            parts.percentEncodedPath == source.percentEncodedPath,
            parts.query == nil, Self.isLocal(original)
        else { return nil }
        let isRouter = Self.privateIPv4(original)
        self.isRouter = isRouter
        guard isRouter ? typed && source.query == nil : parts.fragment == nil else { return nil }
        parts.fragment = nil
        guard let secure = parts.url else { return nil }
        parts.scheme = "http"
        guard let url = parts.url, let address = WebAddress(url) else { return nil }
        localDevelopment =
            typed
            && (isRouter
                || (original.port != nil && original.port != 80 && original.port != 443
                    && ["localhost", "127.0.0.1", "[::1]"].contains(parts.encodedHost?.lowercased() ?? "")))
        direct = isRouter && explicitHTTP
        plain = url
        self.secure = secure
        site = address.authority + (url.port == nil ? ":80" : "")
    }

    /// Recognizes an address that can only belong to this device or its own network, without resolving a name.
    ///
    /// The system refuses unencrypted pages from any other name.
    ///
    /// - Parameter url: A previously validated web address.
    /// - Returns: True for private and loopback literals, `.local` names and names without a dot.
    static func isLocal(_ url: URL) -> Bool {
        guard WebAddress(url) != nil, let name = url.host()?.lowercased() else { return false }
        let host = name.trimmingCharacters(in: ["[", "]"])
        if let address = IPRange.parseIPv6(host) {
            // Loopback, or a unique local address (fc00::/7).
            return address.high == 0 && address.low == 1 || address.high >> 57 == 0b111_1110
        }
        return privateIPv4(url) || host == "127.0.0.1" || host.hasSuffix(".local") || !host.contains(".")
    }

    /// Removes the part of a private address that no server receives.
    ///
    /// - Parameter url: The address of a load.
    /// - Returns: The address without a fragment for a private IPv4 literal, or the same address.
    static func requested(_ url: URL) -> URL {
        guard privateIPv4(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.fragment = nil
        return parts.url ?? url
    }

    /// Recognizes only canonical RFC 1918 IPv4 literals, without resolving a hostname.
    ///
    /// - Parameter url: A previously validated web address.
    /// - Returns: Whether its literal address belongs to the private IPv4 ranges.
    static func privateIPv4(_ url: URL) -> Bool {
        guard WebAddress(url) != nil, let host = url.host() else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count == 4 else { return false }
        let octets = labels.compactMap { label -> UInt8? in
            guard let value = UInt8(label), String(value) == label else { return nil }
            return value
        }
        guard octets.count == 4, let first = octets.first else { return false }
        return first == 10 || first == 172 && (16...31).contains(octets[1])
            || first == 192 && octets[1] == 168
    }

    /// Checks the final destination of an interactive request, including the effective HTTP port.
    ///
    /// - Parameter url: An untrusted destination supplied by WebKit.
    /// - Returns: True only for the exact private origin in this temporary visit.
    func containsRouterURL(_ url: URL?) -> Bool {
        guard isRouter, let url, WebAddress(url) != nil, url.scheme?.lowercased() == "http" else { return false }
        return url.host() == plain.host() && (url.port ?? 80) == (plain.port ?? 80)
    }

    /// Checks a subsequent main-frame request after the initial credential-free GET.
    ///
    /// - Parameters:
    ///   - request: A link, script navigation, form or redirect in the temporary page.
    ///   - form: Whether the displayed page itself submits a form, such as a router’s sign-in.
    /// - Returns: Whether this request can stay within the same private origin.
    func allowsRouterNavigation(_ request: URLRequest, form: Bool = false) -> Bool {
        containsRouterURL(request.url)
            && (form && request.httpMethod == "POST"
                || request.httpMethod == "GET" && request.httpBody == nil && request.httpBodyStream == nil)
            && request.value(forHTTPHeaderField: "Authorization") == nil
            && request.value(forHTTPHeaderField: "Proxy-Authorization") == nil
    }

    /// Checks an explicit link to another HTTP service on the selected private device.
    ///
    /// - Parameter request: A browser navigation, never a subresource or a form submission.
    /// - Returns: A candidate for a separate native decision, without replaying headers or a body.
    func localLink(_ request: URLRequest) -> HTTPDestination? {
        guard isRouter, let url = request.url, url.scheme?.lowercased() == "http",
            url.host() == plain.host(), WebAddress(url) != nil, url.query() == nil, url.fragment() == nil,
            request.httpMethod == "GET", request.httpBody == nil, request.httpBodyStream == nil,
            request.value(forHTTPHeaderField: "Authorization") == nil,
            request.value(forHTTPHeaderField: "Proxy-Authorization") == nil
        else { return nil }
        return WebAddress.submitted(url, clean: false, typed: true, explicitHTTP: true)?.upgrade
    }

    /// Checks the failure of the original direct request before offering a choice.
    ///
    /// - Parameter error: The pre-commit network error from WebKit.
    /// - Returns: True for a refused connection or timeout, or a local protocol mismatch without trust evidence.
    func permits(_ error: any Error) -> Bool {
        guard let issue = error as? URLError, let failed = issue.failingURL,
            Self.same(Self.requested(failed), secure),
            issue.code == .cannotConnectToHost || issue.code == .timedOut
                || (localDevelopment && issue.code == .secureConnectionFailed)
        else { return false }
        // Foundation reports both a primary cause and parallel failures. A trust
        // failure on any branch rules out an ordinary offer. Keep the eight-error limit across the tree.
        var pending = [error as NSError]
        for remaining in (0..<8).reversed() {
            guard let cause = pending.popLast() else { return true }
            guard cause.userInfo[NSURLErrorFailingURLPeerTrustErrorKey] == nil, !Self.distrusts(cause) else {
                return false
            }
            switch URLError.Code(rawValue: cause.code) {
            case .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateUntrusted,
                .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired,
                .appTransportSecurityRequiresSecureConnection:
                return false
            default: break
            }
            let children = cause.underlyingErrors
            guard children.count <= remaining - pending.count else { return false }
            for child in children { pending.append(child as NSError) }
        }
        return pending.isEmpty
    }

    /// Recognizes a certificate problem that the system’s own TLS code reports by number.
    private static func distrusts(_ cause: NSError) -> Bool {
        guard cause.domain == NSOSStatusErrorDomain, let code = OSStatus(exactly: cause.code) else { return false }
        let certificates: [OSStatus] = [
            errSSLXCertChainInvalid, errSSLBadCert, errSSLUnknownRootCert, errSSLNoRootCert, errSSLCertExpired,
            errSSLCertNotYetValid, errSSLPeerBadCert, errSSLPeerUnsupportedCert, errSSLPeerCertRevoked,
            errSSLPeerCertExpired, errSSLPeerCertUnknown, errSSLPeerUnknownCA, errSSLHostNameMismatch,
        ]
        // Security’s errors about certificates themselves, such as an expired or revoked one.
        return certificates.contains(code) || (-67_899 ... -67_585).contains(code)
    }

    /// Builds the first request without copying any website-supplied headers.
    ///
    /// - Parameter continuing: Whether a confirmed handoff retained this device’s ephemeral store.
    /// - Returns: A new GET with cookie handling limited to that in-memory session.
    func initialRequest(continuing: Bool) -> URLRequest {
        var request = URLRequest(url: plain)
        request.httpShouldHandleCookies = isRouter && continuing
        return request
    }

    /// Matches only the initial credential-free GET in a fresh ephemeral page.
    ///
    /// - Parameter request: The navigation supplied by WebKit.
    /// - Returns: Whether this request can consume the one-use authorization.
    func matches(_ request: URLRequest) -> Bool {
        guard let url = request.url, Self.same(url, plain), request.httpMethod == "GET",
            request.httpBody == nil, request.httpBodyStream == nil
        else { return false }
        return ["Authorization", "Proxy-Authorization", "Cookie", "Referer"].allSatisfy {
            request.value(forHTTPHeaderField: $0) == nil
        }
    }

    /// Compares a response against the consented request, allowing only an implicit root slash.
    ///
    /// - Parameters:
    ///   - url: The actual address WebKit supplied.
    ///   - target: The original checked address.
    /// - Returns: Whether both requests target exactly the same resource.
    static func same(_ url: URL, _ target: URL) -> Bool {
        guard let lhs = WebAddress(url), let rhs = WebAddress(target),
            url.scheme?.lowercased() == target.scheme?.lowercased(), lhs.authority == rhs.authority,
            url.query() == nil, url.fragment() == nil, target.query() == nil, target.fragment() == nil
        else { return false }
        return (url.path().isEmpty ? "/" : url.path()) == (target.path().isEmpty ? "/" : target.path())
    }

    /// Normalizes Settings input without contacting the host or treating it as a search.
    ///
    /// - Parameter input: One ASCII host with an optional port and HTTP scheme.
    /// - Returns: The exact host and port or nil for a public site, a path, credentials or ambiguous input.
    static func exception(_ input: String) -> String? {
        guard input.utf8.count <= 272, input.utf8.allSatisfy({ (32...126).contains($0) }) else { return nil }
        let text = input.trimmingCharacters(in: .whitespaces)
        // plume-allow: Parse an HTTP authority locally without requesting the URL.
        let prefix = "http://"
        let candidate = text.lowercased().hasPrefix(prefix) ? text : prefix + text
        guard let url = URL(string: candidate, encodingInvalidCharacters: false),
            let address = WebAddress(url), url.query() == nil, url.fragment() == nil,
            url.path().isEmpty || url.path() == "/", isLocal(url)
        else { return nil }
        let site = address.authority + (url.port == nil ? ":80" : "")
        return valid(site) ? site : nil
    }

    /// Checks a saved exception without accepting implicit ports, wildcards or paths.
    ///
    /// - Parameter site: The normalized authority in a space record.
    /// - Returns: True for one exact host and port.
    static func valid(_ site: String) -> Bool {
        guard let url = URL(string: "https://" + site, encodingInvalidCharacters: false), url.port != nil else {
            return false
        }
        return WebAddress(url)?.authority == site
    }
}

/// Explicit exceptions shared by one ordinary space, loaded only when needed.
@Observable final class HTTPExceptions {
    /// The last confirmed set.
    ///
    /// A failed or pending write never enables an exception.
    private(set) var sites = Set<String>()
    /// Whether changes must wait for the current store operation.
    private(set) var busy = false
    /// Whether the last read or update failed.
    private(set) var failed = false
    private var loaded = false
    private let read: () async throws -> Set<String>
    private let save: (Set<String>) async throws -> Void

    /// Creates a space list, memory-only unless local storage is supplied.
    ///
    /// - Parameters:
    ///   - read: Loads the local encrypted authorities.
    ///   - save: Replaces only the list in that same space.
    init(
        read: @escaping () async throws -> Set<String> = { [] },
        save: @escaping (Set<String>) async throws -> Void = { _ in }
    ) {
        self.read = read
        self.save = save
    }

    /// Loads the bounded list without opening the database on ordinary navigation.
    func prepare() async {
        guard !loaded, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let values = Set(try await read().map(WebAddress.current))
            guard values.count <= 256, values.allSatisfy(HTTPDestination.valid) else {
                throw LocalStorage.Failure.invalid
            }
            sites = values
            loaded = true
            failed = false
        } catch { failed = true }
    }

    /// Returns whether a failed explicit upgrade has an active exception.
    ///
    /// - Parameter site: A normalized authority including its port.
    /// - Returns: False while loading, changing or recovering from an error.
    func allows(_ site: String) -> Bool {
        loaded && !busy && !failed && sites.contains(site)
    }

    /// Forgets every exception for a host, whatever its port.
    ///
    /// - Parameter host: The host of the site the person wants forgotten.
    /// - Returns: False when the list couldn't be read or saved.
    func forget(host: String) async -> Bool {
        await prepare()
        guard loaded, !busy else { return false }
        for site in sites where URL(string: "https://" + site)?.host()?.lowercased() == host.lowercased() {
            guard await change(site, allow: false) else { return false }
        }
        return true
    }

    /// Persists an owner decision before permitting a visit.
    ///
    /// - Parameters:
    ///   - site: The exact authority, or nil to remove all entries.
    ///   - allow: True to add a single site.
    /// - Returns: Whether the change was stored successfully.
    @discardableResult func change(_ site: String?, allow: Bool) async -> Bool {
        await prepare()
        guard loaded, !busy else { return false }
        var next = sites
        if let site {
            guard HTTPDestination.valid(site) else { return false }
            if allow { next.insert(site) } else { next.remove(site) }
        } else if !allow {
            next.removeAll()
        } else {
            return false
        }
        guard next.count <= 256 else { failed = true; return false }
        busy = true
        defer { busy = false }
        do {
            try await save(next)
            sites = next
            failed = false
            return true
        } catch {
            failed = true
            return false
        }
    }
}
