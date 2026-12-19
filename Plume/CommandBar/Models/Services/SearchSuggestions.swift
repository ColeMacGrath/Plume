import Foundation
import Security

/// Supplies completions for an approved search phrase without any local result data.
protocol SearchSuggestions: Sendable {
    /// Returns bounded phrases for a user edit, or an empty list on failure.
    ///
    /// - Parameter phrase: Only the text in the editable field.
    /// - Returns: Search phrases that can never select a local tab or supply an address.
    func suggestions(for phrase: String) async -> [String]
}

/// An isolated transport that never follows the service to another URL.
nonisolated final class GoogleSuggestions: NSObject, SearchSuggestions, URLSessionTaskDelegate {
    /// Restricts suggestions to short multiword phrases, excluding address syntax and numeric identifiers.
    ///
    /// - Parameter phrase: The current field contents.
    /// - Returns: A GET request, or nil for ambiguous or sensitive input.
    static func request(_ phrase: String) -> URLRequest? {
        guard (4...160).contains(phrase.utf8.count),
            phrase.unicodeScalars.allSatisfy({ $0 == " " || CharacterSet.letters.contains($0) }),
            phrase.split(separator: " ").count >= 2,
            !["http", "https", "ftp", "www", "file", "localhost", "mailto"].contains(
                phrase.split(separator: " ").first?.lowercased() ?? ""),
            let destination = AddressInput.destination(phrase),
            destination == AddressInput.googleSearch(phrase)
        else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "www.google.com"
        parts.path = "/complete/search"
        parts.queryItems = [URLQueryItem(name: "output", value: "chrome"), URLQueryItem(name: "q", value: phrase)]
        guard let url = parts.url else { return nil }
        return URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
    }

    /// Rejects oversized, mismatched or control-bearing service results.
    ///
    /// - Parameters:
    ///   - data: The complete bounded JSON response.
    ///   - phrase: The query that must be echoed.
    /// - Returns: At most three distinct safe completions.
    static func parse(_ data: Data, for phrase: String) -> [String] {
        guard data.count <= 32_768, let reply = try? JSONSerialization.jsonObject(with: data) as? [Any],
            reply.count >= 2, reply[0] as? String == phrase, let values = reply[1] as? [String]
        else { return [] }
        var result: [String] = []
        for value in values.prefix(12) {
            guard !value.isEmpty, value != phrase, !result.contains(value), value.utf8.count <= 200,
                value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                AddressInput.destination(value) == AddressInput.googleSearch(value)
            else { continue }
            result.append(value)
            if result.count == 3 { break }
        }
        return result
    }

    /// Creates a credential-free transport that cannot fall back below TLS 1.3.
    ///
    /// - Returns: A fresh session policy. The peer and system negotiate the key exchange.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForResource = 4
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
        return configuration
    }

    /// Reads a small response over a new session with no shared cookies or credentials.
    ///
    /// - Parameter phrase: A candidate phrase from the command field.
    /// - Returns: Validated search terms, or no matches on cancellation or failure.
    @concurrent func suggestions(for phrase: String) async -> [String] {
        guard !Task.isCancelled, let request = Self.request(phrase) else { return [] }
        let configuration = Self.configuration()
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: self)
            guard response.url == request.url, (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            var data = Data()
            for try await byte in bytes {
                guard !Task.isCancelled, data.count < 32_768 else { return [] }
                data.append(byte)
            }
            return Self.parse(data, for: phrase)
        } catch { return [] }
    }

    /// Rejects all HTTP redirects, including redirects to the same host.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
