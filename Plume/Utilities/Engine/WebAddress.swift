import Foundation
import Network

/// A bounded web address with an unambiguous ASCII host and no embedded credentials.
nonisolated struct WebAddress: Sendable, Equatable {
    /// The maximum size of input or an encoded address, in bytes.
    static let limit = 8192

    /// The validated absolute URL.
    let url: URL

    /// The ASCII host and explicit port, without a path or user information.
    ///
    /// An IPv6 address has the one spelling that both engines use, however it was typed, so rules for a site can’t be
    /// avoided with another one.
    let authority: String

    /// An explicit HTTP source retained for this submission only, never for a committed or decoded page.
    private(set) var upgrade: HTTPDestination?

    /// Whether this submission asked for a public site over HTTP, which Plume opens only over HTTPS.
    ///
    /// It chooses the words of an error page and permits nothing.
    private(set) var askedForHTTP = false

    /// Only a typed private root may start a separate review after a failed secure attempt.
    private(set) var canReviewRouter = false

    /// Builds an independent HTTP choice without carrying any HTTPS path or parameters.
    var routerReview: HTTPDestination? {
        guard canReviewRouter, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "http"
        guard let plain = parts.url else { return nil }
        return HTTPDestination(plain, upgraded: self, typed: true, explicitHTTP: false)
    }

    /// Prepares a secure visit and preserves the source only for an explicit HTTP submission.
    ///
    /// - Parameters:
    ///   - url: The original address, before a scheme change.
    ///   - clean: Whether to remove recognized tracking fields.
    ///   - typed: True only for a direct submission from a browser field.
    ///   - explicitHTTP: True only if the person entered the HTTP scheme.
    /// - Returns: A checked HTTPS address, or nil for invalid input.
    static func submitted(_ url: URL, clean: Bool = true, typed: Bool = false, explicitHTTP: Bool = false) -> Self? {
        guard Self(url) != nil, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if parts.scheme?.lowercased() == "http", parts.port == 80 { parts.port = nil }
        parts.scheme = "https"
        guard let secure = parts.url.flatMap(Self.init) else { return nil }
        var result = clean ? LinkPrivacy.clean(secure) : secure
        result.canReviewRouter =
            typed && !explicitHTTP && parts.query == nil
            && (parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/") && parts.port == nil
            && HTTPDestination.privateIPv4(url)
        result.askedForHTTP = url.scheme?.lowercased() == "http" && !HTTPDestination.isLocal(url)
        result.upgrade = HTTPDestination(url, upgraded: result, typed: typed, explicitHTTP: explicitHTTP)
        return result
    }

    /// Checks a web URL before it crosses the engine boundary.
    ///
    /// Fails for a non-web scheme, ambiguous host, invalid port or oversized input.
    ///
    /// - Parameter url: A candidate address from WebKit or the address field.
    init?(_ url: URL) {
        let raw = url.absoluteString
        guard raw.utf8.count <= Self.limit, !raw.contains("\\"),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
            let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
            parts.user == nil, parts.password == nil,
            let host = parts.encodedHost?.lowercased(), Self.valid(host)
        else { return nil }

        let source = raw.dropFirst(scheme.utf8.count + 3).prefix { !"/?#".contains($0) }
        var authority = host
        if let port = parts.port {
            guard (1...65535).contains(port) else { return nil }
            authority += ":\(port)"
        }
        guard source.lowercased() == authority else { return nil }
        self.url = url.absoluteURL
        self.authority = Self.canonical(host) + authority.dropFirst(host.count)
    }

    /// Brings a site saved by an earlier version to today’s spelling.
    ///
    /// Only an IPv6 address can differ. Check the result like any other saved site.
    ///
    /// - Parameter site: An authority, such as `[2001:0db8::1]:8080`.
    /// - Returns: The same site with a canonical address, or the text itself for anything else.
    static func current(_ site: String) -> String {
        guard let end = site.lastIndex(of: "]") else { return site }
        return canonical(String(site[...end])) + site[site.index(after: end)...]
    }

    private static func canonical(_ host: String) -> String {
        guard host.hasPrefix("["), let address = IPRange.parseIPv6(String(host.dropFirst().dropLast())) else {
            return host
        }
        return "[" + IPRange.canonicalIPv6(high: address.high, low: address.low) + "]"
    }

    /// Returns a cleaned HTTPS destination without credentials, literal IPs, local names or unusual ports.
    /// - Parameter url: An untrusted address from the pipe or the document.
    /// - Returns: A validated destination, or nil for an unsupported or sensitive URL.
    static func assistantDestination(_ url: URL) -> WebAddress? {
        guard url.scheme == "https", !WebKitPage.signInAddress(url), url.port == nil,
            let address = WebAddress.submitted(url), let last = address.authority.split(separator: ".").last,
            address.authority.contains("."), last.contains(where: \.isLetter),
            ![
                "local", "localhost", "localdomain", "internal", "intranet", "private", "corp", "lan", "home", "arpa",
            ].contains(String(last)),
            !address.authority.hasPrefix("[")
        else { return nil }
        return address
    }

    private static func valid(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253, !host.contains("%") else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            return IPv6Address(String(host.dropFirst().dropLast())) != nil
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last else { return false }
        if last.allSatisfy(\.isNumber) || (last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(\.isHexDigit)) {
            // Require four decimal octets. WebKit can interpret shorter or padded forms differently.
            return labels.count == 4
                && labels.allSatisfy { label in
                    guard let byte = UInt8(label) else { return false }
                    return String(byte) == label
                }
        }
        return labels.allSatisfy { label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
