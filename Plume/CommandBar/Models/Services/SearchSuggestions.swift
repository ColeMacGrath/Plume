import Foundation
import Network
import Security

/// Supplies completions for an approved search phrase without any local result data.
protocol SearchSuggestions: Sendable {
    /// Returns bounded phrases for a user edit, or an empty list on failure.
    ///
    /// - Parameter phrase: Only the text in the editable field.
    /// - Returns: Search phrases that can never select a local tab or supply an address.
    func suggestions(for phrase: String) async -> [String]
}

/// Reads live routing settings for every edit and drops results if the policy changes in flight.
final class RoutedSuggestions: SearchSuggestions {
    private weak var proxy: ProxyController?
    private let space: UUID

    /// Binds requests to one ordinary space.
    init(proxy: ProxyController, space: UUID) {
        self.proxy = proxy
        self.space = space
    }

    func suggestions(for phrase: String) async -> [String] {
        #if PLUME_STORE
            guard let proxy, !proxy.closed, SearchProviders.shared.choice == "g" else { return [] }
            let service = GoogleSuggestions()
        #else
            guard let proxy, proxy.ready, !proxy.lockedOut, SearchProviders.shared.choice == "g",
                proxy.configuration.permits(.suggestions, in: space)
            else { return [] }
            let service = GoogleSuggestions(
                proxyEngine: proxy.engine, spaceID: space, credentials: proxy.currentCredentials(for: space))
        #endif
        let task = Task { await service.suggestions(for: phrase) }
        let token = proxy.addObserver { task.cancel() }
        defer { proxy.removeObserver(token) }
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        return task.isCancelled || SearchProviders.shared.choice != "g" ? [] : result
    }
}

/// An isolated transport that never follows the service to another URL.
nonisolated final class GoogleSuggestions: NSObject, SearchSuggestions, URLSessionTaskDelegate {
    #if !PLUME_STORE
        private let proxyEngine: ProxyRuleEngine?
        private let spaceID: UUID?
        private let credentials: [UUID: ProxyCredential]

        /// Creates a suggestions client bound to an optional proxy rule engine.
        ///
        /// - Parameters:
        ///   - proxyEngine: Active proxy policy snapshot for the owning space.
        ///   - spaceID: Owning ordinary space identifier.
        ///   - credentials: Keychain credentials keyed by endpoint identifier.
        init(
            proxyEngine: ProxyRuleEngine? = nil,
            spaceID: UUID? = nil,
            credentials: [UUID: ProxyCredential] = [:]
        ) {
            self.proxyEngine = proxyEngine
            self.spaceID = spaceID
            self.credentials = credentials
            super.init()
        }
    #endif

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

    #if !PLUME_STORE
        /// Creates a credential-free transport that cannot fall back below TLS 1.3.
        ///
        /// When a proxy policy applies to the suggestion endpoint, attaches fail-closed `proxyConfigurations`.
        /// Returns `nil` when the kill switch blocks the request so no connection is attempted.
        ///
        /// - Parameters:
        ///   - proxyEngine: Optional proxy policy governing this space.
        ///   - spaceID: Owning space identifier.
        ///   - credentials: Keychain proxy credentials.
        ///   - url: Target suggestion URL.
        /// - Returns: A fresh session policy, or `nil` when blocked locally.
        static func configuration(
            proxyEngine: ProxyRuleEngine? = nil,
            spaceID: UUID? = nil,
            credentials: [UUID: ProxyCredential] = [:],
            url: URL? = nil
        ) -> URLSessionConfiguration? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.urlCredentialStorage = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.timeoutIntervalForResource = 4
            configuration.tlsMinimumSupportedProtocolVersion = .TLSv13
            if let proxyEngine {
                guard !proxyEngine.lockedOut, proxyEngine.configuration.permits(.suggestions, in: spaceID)
                else { return nil }
                let checkURL = url ?? URL(string: "https://www.google.com/complete/search")
                if let checkURL {
                    let decision = proxyEngine.decision(for: checkURL, spaceID: spaceID)
                    if case .blocked = decision { return nil }
                    var promoted: [UUID: Set<String>] = [:]
                    if case .proxy(let endpoint, _) = decision {
                        let host = ProxyEndpoint.cleanHost(checkURL.host() ?? "")
                        if proxyEngine.needsPromotion(host: host, path: checkURL.path(), spaceID: spaceID) {
                            promoted[endpoint.id] = [host]
                        }
                    }
                    let configs = ProxyNetworkConfig.configurations(
                        engine: proxyEngine,
                        spaceID: spaceID,
                        promotedHosts: promoted,
                        credentials: credentials
                    )
                    if !configs.isEmpty {
                        configuration.proxyConfigurations = configs
                    }
                }
            }
            return configuration
        }
    #endif

    /// Creates a credential-free transport without proxy overrides.
    ///
    /// - Returns: A fresh session policy requiring TLS 1.3.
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
    /// - Returns: Validated search terms, or no matches on cancellation, kill-switch block, or failure.
    @concurrent func suggestions(for phrase: String) async -> [String] {
        guard !Task.isCancelled, let request = Self.request(phrase) else { return [] }
        #if PLUME_STORE
            let configuration = Self.configuration()
        #else
            guard
                let configuration = Self.configuration(
                    proxyEngine: proxyEngine, spaceID: spaceID, credentials: credentials, url: request.url)
            else { return [] }
        #endif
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
