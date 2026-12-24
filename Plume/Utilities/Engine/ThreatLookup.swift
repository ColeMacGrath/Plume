import CryptoKit
import Foundation
import Network

/// Google Safe Browsing v5 lookups for public HTTPS main documents.
///
/// No URL, title or profile ID is transmitted.
nonisolated enum ThreatLookup {
    /// Sanitized failure categories.
    ///
    /// Never expose a request, response body or credential in UI or logs.
    enum Failure: Error {
        case missingKey, rejected, quota, service, connection, invalidResponse, withheld, unsupported, pending

        /// Actionable sidebar text for the current page only.
        var explanation: String {
            switch self {
            case .missingKey: String(localized: "Add your Safe Browsing key in Privacy.")
            case .rejected:
                String(localized: "Google rejected the request. Check the key and Safe Browsing API access.")
            case .quota: String(localized: "Google’s Safe Browsing quota was reached. Try again later.")
            case .service: String(localized: "Google Safe Browsing is temporarily unavailable.")
            case .connection: String(localized: "Couldn’t reach Google Safe Browsing.")
            case .invalidResponse: String(localized: "Couldn’t verify Google’s response.")
            case .withheld: String(localized: "Safe Browsing paused by routing rules.")
            case .unsupported: String(localized: "This address can’t be checked.")
            case .pending: String(localized: "This page hasn’t been checked.")
            }
        }
    }

    /// A bounded collection of matching hashes, valid only for the returned lifetime.
    struct Answer: Sendable {
        /// Unsafe full hashes after filtering unsupported threat types and attributes.
        let matches: Set<Data>
        /// Monotonic deadline for the positive and negative entries.
        let expires: ContinuousClock.Instant
    }

    private struct Reply: Decodable {
        let cacheDuration: String
        let fullHashes: [Match]?
        struct Match: Decodable {
            let fullHash: Data
            let fullHashDetails: [Detail]
        }
        struct Detail: Decodable {
            let threatType: String
            let attributes: [String]?
        }
    }

    /// Undoes percent-encoding until nothing encoded is left, however often it was repeated.
    ///
    /// Each new byte can only finish an escape at the end of what is already decoded, so one pass is enough and no
    /// address is too deeply encoded to check. The result is bytes, because it needn’t be valid text.
    private static func unescape(_ input: String) -> [UInt8] {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: byte - 48
            case 65...70: byte - 55
            case 97...102: byte - 87
            default: nil
            }
        }
        var result: [UInt8] = []
        for byte in input.utf8 {
            result.append(byte)
            while result.count >= 3, result[result.count - 3] == 37,
                let high = digit(result[result.count - 2]), let low = digit(result[result.count - 1])
            {
                result.replaceSubrange((result.count - 3)..., with: [high << 4 | low])
            }
        }
        return result
    }

    private static func escaped(_ input: [UInt8]) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        for byte in input {
            if byte <= 32 || byte >= 127 || byte == 35 || byte == 37 {
                result.append(contentsOf: [37, hex[Int(byte >> 4)], hex[Int(byte & 15)]])
            } else {
                result.append(byte)
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    /// The names Google may list an address under: the exact host and up to four domains above it.
    ///
    /// The shortest one is the domain its owner registered. A suffix that unrelated owners share, such as `co.uk`,
    /// is never looked up.
    private static func names(_ host: String) -> Set<String> {
        let labels = host.split(separator: ".")
        let owned = PasskeyRequest.domain(of: host).split(separator: ".").count
        return Set((owned..<max(owned, min(labels.count, owned + 4))).map { labels.suffix($0).joined(separator: ".") })
            .union([host])
    }

    private static func isLocal(_ address: UInt32) -> Bool {
        switch (address >> 24, address >> 16) {
        case (0, _), (10, _), (127, _), (169, 0xa9fe), (172, 0xac10...0xac1f), (192, 0xc0a8), (100, 0x6440...0x647f),
            (224..., _):
            true
        default: false
        }
    }

    /// Derives bounded suffix and path expressions from Chromium’s serialized destination.
    ///
    /// Follows Google’s [URLs and Hashing](https://developers.google.com/safe-browsing/reference/URLs.and.Hashing).
    ///
    /// - Returns: No expressions for local addresses or malformed input.
    static func expressions(_ url: URL) -> Set<String> {
        guard url.scheme == "https", url.user == nil, url.password == nil,
            url.absoluteString.utf8.count <= 8192, let raw = url.host()
        else { return [] }
        let path = unescape(url.path(percentEncoded: true))
        let host = ProxyEndpoint.cleanHost(raw)
        guard ProxyEndpoint.isValidHost(host), !ProxyEndpoint.isLoopbackHost(host), !ProxyEndpoint.isLocalName(host),
            ![".invalid", ".example", ".test", ".local", ".internal", ".onion", ".home.arpa"].contains(
                where: host.hasSuffix)
        else { return [] }
        let hosts: Set<String>
        if let address = IPRange.parseIPv4(host) {
            guard !isLocal(address) else { return [] }
            hosts = [host]
        } else if let address = IPRange.parseIPv6(host) {
            // Google lists the IPv4 address that such an IPv6 address stands for.
            if let inner = IPRange.embeddedIPv4(high: address.high, low: address.low) {
                guard !isLocal(inner) else { return [] }
                hosts = [IPRange.formatIPv4(inner)]
            } else {
                guard address.high >> 61 == 1 else { return [] }
                hosts = ["[" + IPRange.canonicalIPv6(high: address.high, low: address.low) + "]"]
            }
        } else {
            hosts = names(host)
        }
        let slash = UInt8(ascii: "/")
        var parts: [ArraySlice<UInt8>] = []
        var last: ArraySlice<UInt8> = []
        for part in path.split(separator: slash) {
            last = part
            if part.elementsEqual("..".utf8) {
                if !parts.isEmpty { parts.removeLast() }
            } else if !part.elementsEqual(".".utf8) {
                parts.append(part)
            }
        }
        let trailing = path.last == slash || last.elementsEqual(".".utf8) || last.elementsEqual("..".utf8)
        func joined(_ count: Int, folder: Bool) -> [UInt8] {
            [slash] + parts.prefix(count).joined(separator: [slash]) + (folder && count > 0 ? [slash] : [])
        }
        let full = joined(parts.count, folder: trailing)
        var paths: Set<[UInt8]> = [full, [slash]]
        if let query = url.query(percentEncoded: true) {
            paths.insert(full + [UInt8(ascii: "?")] + unescape(query))
        }
        for count in 0..<min(4, trailing ? parts.count + 1 : max(1, parts.count)) {
            paths.insert(joined(count, folder: true))
        }
        return Set(hosts.flatMap { host in paths.map { host + escaped($0) } })
    }

    /// Builds full hashes for local confirmation.
    ///
    /// Only the first four bytes of each are sent.
    static func hashes(_ url: URL) -> Set<Data> {
        Set(expressions(url).map { Data(SHA256.hash(data: Data($0.utf8))) })
    }

    /// Constructs the one allowed lookup destination.
    ///
    /// Credentials are added separately.
    static func destination(_ prefixes: Set<Data>) -> URL? {
        guard (1...30).contains(prefixes.count), prefixes.allSatisfy({ $0.count == 4 }) else { return nil }
        var components = URLComponents(string: "https://safebrowsing.googleapis.com/v5/hashes:search")
        // Escape all base64 punctuation, including padding, before the query reaches an HTTP parser.
        let encoded = prefixes.map { $0.base64EncodedString() }.sorted()
        components?.percentEncodedQuery = encoded.map {
            "hashPrefixes="
                + $0.replacingOccurrences(of: "+", with: "%2B")
                .replacingOccurrences(of: "/", with: "%2F").replacingOccurrences(of: "=", with: "%3D")
        }.joined(separator: "&")
        return components?.url
    }

    /// Verifies the response shape and prefix membership before considering a full-hash match.
    /// - Throws: A decoding or validation error for an unusable response.
    static func parse(_ data: Data, prefixes: Set<Data>) throws -> Answer {
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.cacheDuration.hasSuffix("s"), let seconds = Double(reply.cacheDuration.dropLast()),
            seconds.isFinite, seconds >= 0, seconds <= 315_576_000_000
        else { throw URLError(.cannotParseResponse) }
        var matches = Set<Data>()
        for match in reply.fullHashes ?? [] {
            guard match.fullHash.count == 32, prefixes.contains(match.fullHash.prefix(4)),
                !match.fullHashDetails.isEmpty
            else { throw URLError(.cannotParseResponse) }
            // Google defines attributes only for trial matches and for frames. It asks clients to skip a detail that
            // has a value they don’t know. Plume checks main documents, so any attribute means no warning.
            if match.fullHashDetails.contains(where: {
                ["MALWARE", "SOCIAL_ENGINEERING", "UNWANTED_SOFTWARE"].contains($0.threatType)
                    && ($0.attributes ?? []).isEmpty
            }) {
                matches.insert(match.fullHash)
            }
        }
        return Answer(matches: matches, expires: .now + .seconds(seconds))
    }

    /// Binds a validated key only to the fixed Google origin, never to a page or a redirect.
    /// - Returns: An HTTPS request with a credential header, or nil for invalid input.
    static func request(_ prefixes: Set<Data>, key: String) -> URLRequest? {
        guard BrowsingKey.valid(key), let url = destination(prefixes) else { return nil }
        // The v5 endpoint can return binary protobuf for a generic Accept header.
        // Specify the REST representation without re-encoding the base64 prefix query.
        guard let jsonURL = URL(string: url.absoluteString + "&alt=json") else { return nil }
        var request = URLRequest(url: jsonURL)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// Accept only a bounded JSON response from the exact requested URL.
    static func accepts(_ response: URLResponse, for url: URL) -> Bool {
        guard let http = response as? HTTPURLResponse else { return false }
        return http.statusCode == 200 && http.url == url && http.mimeType == "application/json"
            && http.expectedContentLength <= 65536
    }

    /// Interprets only the HTTP status without retaining Google’s error body.
    static func failure(_ status: Int) -> Failure {
        switch status {
        case 400, 401, 403: .rejected
        case 429: .quota
        case 500...599: .service
        default: .invalidResponse
        }
    }

    /// Performs one bounded, cookie-free request and refuses all redirects.
    /// - Returns: A verified reply or a sanitized cause for unavailable protection.
    @concurrent static func fetch(_ prefixes: Set<Data>, via route: [ProxyConfiguration]) async -> Result<
        Answer, Failure
    > {
        guard let key = await BrowsingKey.shared.read(), !Task.isCancelled,
            let request = request(prefixes, key: key), let url = request.url
        else { return .failure(.missingKey) }
        let policy = URLSessionConfiguration.ephemeral
        policy.urlCache = nil
        policy.urlCredentialStorage = nil
        policy.httpCookieStorage = nil
        policy.httpShouldSetCookies = false
        policy.tlsMinimumSupportedProtocolVersion = .TLSv13
        policy.timeoutIntervalForRequest = 3
        policy.timeoutIntervalForResource = 5
        policy.proxyConfigurations = route
        let client = URLSession(configuration: policy)
        defer { client.invalidateAndCancel() }
        do {
            let (bytes, response) = try await client.bytes(for: request, delegate: NoRedirects())
            guard accepts(response, for: url) else {
                return .failure(failure((response as? HTTPURLResponse)?.statusCode ?? 0))
            }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 65536, !Task.isCancelled else { return .failure(.invalidResponse) }
                data.append(byte)
            }
            guard let answer = try? parse(data, prefixes: prefixes) else { return .failure(.invalidResponse) }
            return .success(answer)
        } catch { return .failure(.connection) }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
}
