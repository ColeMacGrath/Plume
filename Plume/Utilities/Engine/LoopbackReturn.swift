import Foundation
import Network

/// The address on this Mac where an app waits for the end of a sign-in that it started.
///
/// Developer tools often listen on a local port instead of claiming a URL scheme. Plume never opens that plain HTTP
/// address as a page. It hands over one matching answer, and nothing else on this Mac becomes reachable to a website.
nonisolated struct LoopbackReturn: Sendable {
    /// What the waiting app replied.
    enum Answer: Equatable, Sendable {
        /// The app took the answer, and may name a secure page to show next.
        case accepted(next: WebAddress?)
        /// Nothing answered on that port.
        case silent
    }

    /// The host and port of the waiting app, for the question shown to the person.
    let site: String
    /// The secure site that started the sign-in, without its default port.
    let issuer: String
    private let host: String
    private let port: UInt16
    private let path: String
    private let state: String
    private let expires: ContinuousClock.Instant

    /// Recognizes a code request that names one explicit local port and an unguessable state.
    ///
    /// - Parameters:
    ///   - request: The original HTTPS address from the app, before link cleaning.
    ///   - now: The start of the ten-minute window.
    init?(_ request: URL, now: ContinuousClock.Instant = .now) {
        guard request.scheme?.lowercased() == "https", let source = WebAddress(request),
            let items = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems,
            Self.value("response_type", in: items) == "code",
            let state = Self.value("state", in: items), (16...2048).contains(state.utf8.count),
            let redirect = Self.value("redirect_uri", in: items),
            let url = URL(string: redirect, encodingInvalidCharacters: false), url.scheme == "http",
            let address = WebAddress(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.encodedHost?.lowercased(), ["localhost", "127.0.0.1", "[::1]"].contains(host),
            let number = parts.port, let port = UInt16(exactly: number), port >= 1024,
            parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil
        else { return nil }
        site = address.authority
        issuer = DeviceRequest.authority(source)
        self.host = host
        self.port = port
        path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        self.state = state
        expires = now + .seconds(600)
    }

    /// Checks one proposed return against the app’s own request.
    ///
    /// An engine may already have upgraded the address to HTTPS, so both forms count. The app gets plain HTTP.
    ///
    /// - Parameters:
    ///   - url: A main-frame destination chosen by the page.
    ///   - now: The current monotonic time.
    /// - Returns: True only for the same host, port, path and state, with exactly one code or error.
    func matches(_ url: URL, now: ContinuousClock.Instant = .now) -> Bool {
        guard now < expires, url.baseURL == nil, WebAddress(url) != nil,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.encodedHost?.lowercased() == host, parts.port == Int(port), parts.percentEncodedFragment == nil,
            (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) == path,
            let items = parts.queryItems, Self.value("state", in: items) == state
        else { return false }
        return items.count(where: { $0.name == "code" || $0.name == "error" }) == 1
    }

    /// Hands a matching return to the waiting app over the loopback interface, without cookies or page data.
    ///
    /// - Parameter url: A return that ``matches(_:now:)`` accepted.
    /// - Returns: The app’s reply, or ``Answer/silent`` after three seconds without one from each local address.
    @concurrent func deliver(_ url: URL) async -> Answer {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
            (path + query).utf8.allSatisfy({ (0x21...0x7e).contains($0) }),
            let port = NWEndpoint.Port(rawValue: port)
        else { return .silent }
        let request = Data("GET \(path)?\(query) HTTP/1.1\r\nHost: \(site)\r\nConnection: close\r\n\r\n".utf8)
        // Fixed addresses keep a changed hosts file or a DNS server from sending the code to another machine.
        let hosts: [NWEndpoint.Host] =
            switch host {
            case "localhost": [.ipv4(.loopback), .ipv6(.loopback)]
            case "[::1]": [.ipv6(.loopback)]
            default: [.ipv4(.loopback)]
            }
        for host in hosts where !Task.isCancelled {
            if let reply = await Self.exchange(request, host: host, port: port) { return reply }
        }
        return .silent
    }

    private static func exchange(_ request: Data, host: NWEndpoint.Host, port: NWEndpoint.Port) async -> Answer? {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.preferNoProxies = true
        let connection = NWConnection(host: host, port: port, using: parameters)
        // Cancelling the connection finishes the stream, so a silent app can’t hold the sign-in open.
        let limit = Task {
            try await Task.sleep(for: .seconds(3))
            connection.cancel()
        }
        defer {
            limit.cancel()
            connection.cancel()
        }
        let replies = AsyncStream<Data> { continuation in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: request, completion: .contentProcessed { _ in })
                    receive(on: connection, atMost: longest, into: continuation)
                // A refused local port waits for a network change that will never help.
                case .waiting, .failed, .cancelled: continuation.finish()
                case .setup, .preparing: break
                @unknown default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        return await answer(replies)
    }

    /// The most bytes of a reply that Plume reads.
    private static let longest = 16384

    /// Reads on until the app closes, fails, or has sent as much as Plume accepts.
    private static func receive(
        on connection: NWConnection, atMost limit: Int, into replies: AsyncStream<Data>.Continuation
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit) { data, _, isComplete, error in
            let rest = limit - (data?.count ?? 0)
            if let data { replies.yield(data) }
            guard !isComplete, error == nil, rest > 0 else { return replies.finish() }
            receive(on: connection, atMost: rest, into: replies)
        }
    }

    /// Joins the pieces of a reply until its header is complete.
    ///
    /// - Parameter pieces: Untrusted bytes in the order they arrived.
    /// - Returns: The app’s answer, or nil when nothing came back at all.
    static func answer(_ pieces: some AsyncSequence<Data, Never>) async -> Answer? {
        var reply = Data()
        for await piece in pieces {
            reply.append(piece)
            if endsHeader(reply) { break }
        }
        return reply.isEmpty ? nil : answer(reply)
    }

    private static func endsHeader(_ reply: Data) -> Bool { reply.firstRange(of: Data("\r\n\r\n".utf8)) != nil }

    /// Reads the start of the app’s HTTP reply.
    ///
    /// Its text is never shown.
    ///
    /// - Parameter reply: Untrusted bytes from the local port.
    /// - Returns: ``Answer/silent`` for anything but HTTP. Only a redirect to a secure address names a next page, and
    ///   only once the whole header is there. A shorter address could lead somewhere else.
    static func answer(_ reply: Data) -> Answer {
        let lines = String(decoding: reply, as: UTF8.self).components(separatedBy: "\r\n")
        guard let status = lines.first, status.hasPrefix("HTTP/1.") else { return .silent }
        guard endsHeader(reply), status.split(separator: " ").dropFirst().first?.first == "3",
            let header = lines.dropFirst().prefix(while: { !$0.isEmpty })
                .first(where: { $0.lowercased().hasPrefix("location:") }),
            let url = URL(
                string: header.dropFirst(9).trimmingCharacters(in: .whitespaces), encodingInvalidCharacters: false),
            url.scheme?.lowercased() == "https"
        else { return .accepted(next: nil) }
        return .accepted(next: WebAddress(url))
    }

    private static func value(_ name: String, in items: [URLQueryItem]) -> String? {
        let matches = items.filter { $0.name == name }
        return matches.count == 1 ? matches.first?.value : nil
    }
}
