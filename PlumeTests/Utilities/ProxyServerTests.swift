#if PLUME_TEST_DEVICES
    import Foundation
    import Network
    import Synchronization
    import Testing

    @testable import Plume

    /// Follows real requests to a proxy and to a website, which are both on this Mac.
    ///
    /// The sandbox of Plume rightly refuses to be a server, so only the separate `.offlineaudit.debug` host can run this.
    /// See <doc:Testing>.
    struct ProxyServerTests {
        /// Names below `localhost` always lead here, so the direct way works and a leak would show.
        ///
        /// The request uses HTTPS like every page. App Transport Security refuses plain HTTP to such a name, and macOS
        /// never sends `localhost` itself through a proxy. No server here has a certificate, so each request ends after
        /// its first bytes. Those bytes tell which way it took.
        @Test(.timeLimit(.minutes(1)))
        func `A refused proxy never lets the request take the direct way`() async throws {
            let website = try await CountingServer.start()
            let proxy = try await CountingServer.start()
            defer { website.stop(); proxy.stop() }
            let endpoint = ProxyEndpoint(name: "Fixture", scheme: .http, host: "127.0.0.1", port: proxy.port)
            let closed = ProxyEndpoint(name: "Closed", scheme: .http, host: "127.0.0.1", port: 9)
            let url = try #require(URL(string: "https://nest.localhost:\(website.port)/secret"))
            let tunnel = "CONNECT nest.localhost:\(website.port) HTTP/1.1"

            func ask(_ server: ProxyEndpoint, failover: Bool) async throws {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 5
                let route = try #require(
                    ProxyNetworkConfig.makeConfiguration(
                        for: server, allowFailover: failover, matchDomains: ["nest.localhost"]))
                configuration.proxyConfigurations = [route]
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }
                await #expect(throws: URLError.self) { try await session.data(from: url) }
            }

            // The direct way really works, so its silence below means something.
            try await ask(closed, failover: true)
            #expect(website.requests.first == CountingServer.secure && proxy.requests.isEmpty)
            let direct = website.requests.count

            // A working proxy receives the request.
            try await ask(endpoint, failover: false)
            #expect(Array(proxy.requests.prefix(2)) == [tunnel, CountingServer.secure])
            #expect(website.requests.count == direct)

            // One that refuses is asked, and nothing else is.
            proxy.refuse()
            let asked = proxy.requests.count
            try await ask(endpoint, failover: false)
            #expect(proxy.requests.count > asked && proxy.requests.dropFirst(asked).allSatisfy { $0 == tunnel })
            try await ask(closed, failover: false)
            #expect(website.requests.count == direct, "The request took the direct way: \(website.requests)")
        }
    }

    /// A server on this Mac that writes down the start of each request.
    ///
    /// As a proxy it opens the tunnel and reads what comes through it itself, so nothing travels further.
    private nonisolated final class CountingServer: Sendable {
        /// Stands for the first bytes of a secure connection.
        static let secure = "TLS"

        private let listener: NWListener
        private let state = Mutex((requests: [String](), refuses: false))

        var requests: [String] { state.withLock { $0.requests } }
        var port: UInt16 { listener.port?.rawValue ?? 0 }

        private init() throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            listener = try NWListener(using: parameters)
        }

        static func start() async throws -> CountingServer {
            let server = try CountingServer()
            server.listener.newConnectionHandler = { [weak server] connection in
                connection.start(queue: .global())
                server?.answer(connection)
            }
            server.listener.start(queue: .global())
            try await settle { server.port != 0 }
            return server
        }

        /// Answers every later request with an error of the proxy.
        func refuse() { state.withLock { $0.refuses = true } }
        func stop() { listener.cancel() }

        private func answer(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
                guard let self, let data else { return connection.cancel() }
                // A TLS record that opens a connection starts with this byte.
                let isSecure = data.first == 0x16
                let line = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                let refuses = state.withLock { state in
                    state.requests.append(isSecure ? Self.secure : line)
                    return state.refuses
                }
                guard line.hasPrefix("CONNECT "), !isSecure else { return connection.cancel() }
                let status = refuses ? "502 Bad Gateway\r\nContent-Length: 0" : "200 OK"
                connection.send(
                    content: Data("HTTP/1.1 \(status)\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                if refuses { connection.cancel() } else { answer(connection) }
            }
        }
    }
#endif
