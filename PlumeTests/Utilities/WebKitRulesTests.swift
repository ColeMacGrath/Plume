import Foundation
import Network
import Synchronization
import Testing
import WebKit

#if os(iOS)
    /// Asks WebKit itself about two answers that Plume relies on and Apple doesn't document.
    ///
    /// Every request stays on this device. Plume only takes files over HTTPS, so a whole download through Plume needs a
    /// real server and a check by hand. These run on iPhone and iPad only, because the Mac app's sandbox rightly refuses to
    /// be a server.
    @MainActor @Suite(.serialized) struct WebKitRulesTests {
        /// Every resume failed once, because WebKit has no original request for a continued download.
        @Test func `A continued download names no request and ends complete`() async throws {
            let server = try await LocalServer.start()
            defer { server.stop() }
            let view = WKWebView(frame: .zero, configuration: Self.configuration)
            let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            let observer = Observer(file)
            let first = await view.startDownload(using: URLRequest(url: server.address("file")))
            first.delegate = observer
            try await until { (first.progress.completedUnitCount) >= 65_536 }
            let data = try #require(await first.cancel())
            server.release()
            let second = await view.resumeDownload(fromResumeData: data)
            second.delegate = observer
            #expect(second.originalRequest == nil)
            #expect(second.webView === view)
            try await until { observer.isFinished || observer.error != nil }
            #expect(observer.error == nil)
            #expect(try Data(contentsOf: file) == LocalServer.file)
            #expect(server.ranges.contains { $0.hasPrefix("bytes=") && $0 != "bytes=0-" })
        }

        /// Plume names the server that sends a person on to an app, only when WebKit ties both to one navigation.
        @Test func `A server redirect to an app belongs to the navigation that led there`() async throws {
            let server = try await LocalServer.start()
            defer { server.stop() }
            let view = WKWebView(frame: .zero, configuration: Self.configuration)
            let watcher = Watcher()
            view.navigationDelegate = watcher
            let navigation = view.load(URLRequest(url: server.address("app")))
            try await until { watcher.app != nil }
            let action = try #require(watcher.app)
            #expect(action.request.url?.absoluteString == "plume-sample://return?code=1")
            #expect(navigation != nil && action.mainFrameNavigation === navigation)
            // A script that leaves for an app by itself has no such navigation.
            watcher.app = nil
            view.load(URLRequest(url: server.address("script")))
            try await until { watcher.app != nil }
            #expect(watcher.app?.mainFrameNavigation !== navigation)
        }

        private static var configuration: WKWebViewConfiguration {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return configuration
        }

        private func until(_ done: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(15)
            while !done(), .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(done())
        }

        private final class Observer: NSObject, WKDownloadDelegate {
            let file: URL
            var isFinished = false
            var error: (any Error)?
            init(_ file: URL) { self.file = file }

            func download(_: WKDownload, decideDestinationUsing _: URLResponse, suggestedFilename _: String) async
                -> URL?
            {
                file
            }
            func downloadDidFinish(_: WKDownload) { isFinished = true }
            func download(_: WKDownload, didFailWithError error: any Error, resumeData _: Data?) { self.error = error }
        }

        private final class Watcher: NSObject, WKNavigationDelegate {
            var app: WKNavigationAction?

            func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
                guard action.request.url?.scheme == "plume-sample" else { return .allow }
                app = action
                return .cancel
            }
        }
    }

    /// A tiny server that only this device can reach.
    private nonisolated final class LocalServer: Sendable {
        /// Two megabytes that differ everywhere, so a gap or a doubled part shows.
        static let file = Data(
            (0..<524_288).flatMap { value in (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
        private static let first = 131_072
        private let listener: NWListener
        private let state = Mutex((ranges: [String](), isReleased: false))

        var ranges: [String] { state.withLock { $0.ranges } }

        private init() throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
            listener = try NWListener(using: parameters)
        }

        static func start() async throws -> LocalServer {
            let server = try LocalServer()
            server.listener.newConnectionHandler = { [weak server] in server?.answer($0) }
            server.listener.start(queue: .global())
            let deadline = ContinuousClock.now + .seconds(5)
            while server.listener.port.map({ $0.rawValue == 0 }) != false, .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(server.listener.port?.rawValue ?? 0 != 0, "\(server.listener.state)")
            return server
        }

        func address(_ path: String) -> URL {
            URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/\(path)") ?? URL(filePath: "/")
        }

        /// Sends the rest of the file from now on.
        func release() { state.withLock { $0.isReleased = true } }
        func stop() { listener.cancel() }

        private func answer(_ connection: NWConnection) {
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
                guard let self, let data else { return connection.cancel() }
                let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
                let path = lines.first?.split(separator: " ").dropFirst().first ?? ""
                switch path {
                case "/file": self.send(lines, over: connection)
                case "/app":
                    self.reply("302 Found", ["Location: plume-sample://return?code=1"], Data(), over: connection)
                default:
                    let page = "<script>onload = () => { location = 'plume-sample://script' }</script>"
                    self.reply("200 OK", ["Content-Type: text/html"], Data(page.utf8), over: connection)
                }
            }
        }

        private func send(_ lines: [String], over connection: NWConnection) {
            let range = lines.first { $0.lowercased().hasPrefix("range:") }?.dropFirst(6).trimmingCharacters(
                in: .whitespaces)
            let (start, isReleased) = state.withLock { state in
                if let range { state.ranges.append(range) }
                return (range.flatMap { Int($0.dropFirst(6).prefix { $0 != "-" }) } ?? 0, state.isReleased)
            }
            let size = Self.file.count
            var head = [
                "Content-Type: application/octet-stream", "Accept-Ranges: bytes", "ETag: \"shore-1\"",
                "Last-Modified: Fri, 25 Dec 2026 08:00:00 GMT",
            ]
            if range != nil { head.append("Content-Range: bytes \(start)-\(size - 1)/\(size)") }
            // The first answer stops in the middle, so there is something left to continue.
            let part = isReleased ? Self.file[start...] : Self.file[start..<min(start + Self.first, size)]
            reply(
                range == nil ? "200 OK" : "206 Partial Content", head, Data(part), length: size - start,
                over: connection)
        }

        private func reply(
            _ status: String, _ head: [String], _ body: Data, length: Int? = nil, over connection: NWConnection
        ) {
            let lines = ["HTTP/1.1 \(status)", "Content-Length: \(length ?? body.count)", "Connection: close"] + head
            let isWhole = length == nil || length == body.count
            connection.send(
                content: Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body,
                completion: .contentProcessed { _ in
                    if isWhole { connection.send(content: nil, isComplete: true, completion: .idempotent) }
                })
        }
    }
#endif
