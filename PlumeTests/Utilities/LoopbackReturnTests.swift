import Foundation
import Testing
import WebKit

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks the return of a sign-in to an app on this Mac, with made-up requests and no listening program.
@Suite(.serialized)
@MainActor struct LoopbackReturnTests {
    nonisolated private static let state = "sample_state_12345"
    nonisolated private static let redirect = "http://localhost:54545/callback"
    nonisolated private static let returned = redirect + "?code=sample&state=" + state

    private static func request(
        to redirect: String = redirect, state: String? = state, type: String = "code", scheme: String = "https",
        extra: [URLQueryItem] = []
    ) throws -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "auth.example"
        parts.path = "/authorize"
        parts.queryItems =
            [URLQueryItem(name: "response_type", value: type), URLQueryItem(name: "redirect_uri", value: redirect)]
            + (state.map { [URLQueryItem(name: "state", value: $0)] } ?? []) + extra
        return try #require(parts.url)
    }

    /// Ignores each real WebKit callback, so a test alone decides when a navigation starts and fails.
    private final class Capture: NSObject, WKNavigationDelegate {
        var action: WKNavigationAction?

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            self.action = action
            return .cancel
        }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    // MARK: Recognizing a request

    @Test(arguments: [
        ("http://localhost:54545/callback", "localhost:54545"),
        ("http://127.0.0.1:1455/auth/callback", "127.0.0.1:1455"),
        ("http://[::1]:8085/", "[::1]:8085"),
    ])
    func `A code request with an explicit local port names the waiting app`(redirect: String, site: String) throws {
        let offer = try #require(LoopbackReturn(try Self.request(to: redirect)))
        #expect(offer.site == site)
        #expect(offer.issuer == "auth.example")
    }

    @Test(arguments: [
        "https://localhost:54545/callback", "http://localhost/callback", "http://localhost:80/callback",
        "http://localhost:1023/callback", "http://auth.example:54545/callback", "http://localhost.example:54545/",
        "http://127.0.0.2:54545/callback", "http://0.0.0.0:54545/callback", "http://10.0.0.1:54545/callback",
        "http://user@localhost:54545/callback", "http://localhost:54545/callback#part",
        "http://localhost:54545/callback?next=other", "sample-app://auth/callback", "file:///callback", "",
    ])
    func `Any other return address never becomes a local offer`(redirect: String) throws {
        #expect(LoopbackReturn(try Self.request(to: redirect)) == nil)
    }

    @Test func `A request needs HTTPS, the code type and one state that nobody can guess`() throws {
        #expect(LoopbackReturn(try Self.request(state: nil)) == nil)
        #expect(LoopbackReturn(try Self.request(state: "short")) == nil)
        #expect(LoopbackReturn(try Self.request(state: String(repeating: "a", count: 2049))) == nil)
        #expect(LoopbackReturn(try Self.request(type: "token")) == nil)
        #expect(LoopbackReturn(try Self.request(scheme: "http")) == nil)
        for name in ["state", "redirect_uri", "response_type"] {
            let twice = [URLQueryItem(name: name, value: "another_value_12345")]
            #expect(LoopbackReturn(try Self.request(extra: twice)) == nil)
        }
    }

    // MARK: Checking a return

    @Test(arguments: [
        returned, "https://localhost:54545/callback?code=sample&state=sample_state_12345",
        "http://localhost:54545/callback?error=access_denied&state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&scope=user%3Aprofile&state=sample_state_12345",
    ])
    func `The matching return is accepted until ten minutes pass`(address: String) throws {
        let now = ContinuousClock.now
        let offer = try #require(LoopbackReturn(try Self.request(), now: now))
        let url = try #require(URL(string: address))
        #expect(offer.matches(url, now: now))
        #expect(!offer.matches(url, now: now + .seconds(601)))
    }

    @Test(arguments: [
        "http://localhost:54546/callback?code=sample&state=sample_state_12345",
        "http://127.0.0.1:54545/callback?code=sample&state=sample_state_12345",
        "http://localhost:54545/other?code=sample&state=sample_state_12345",
        "http://localhost:54545/callback/../other?code=sample&state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&state=another_state_12345",
        "http://localhost:54545/callback?code=sample",
        "http://localhost:54545/callback?state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&code=other&state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&error=denied&state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&state=sample_state_12345&state=sample_state_12345",
        "http://localhost:54545/callback?code=sample&state=sample_state_12345#part",
        "http://user@localhost:54545/callback?code=sample&state=sample_state_12345",
        "sample-app://localhost:54545/callback?code=sample&state=sample_state_12345",
    ])
    func `A changed return is refused`(address: String) throws {
        let offer = try #require(LoopbackReturn(try Self.request()))
        #expect(!offer.matches(try #require(URL(string: address))))
    }

    // MARK: Reading the reply

    @Test func `Only a secure redirect names a next page and other bytes count as silence`() throws {
        func answer(_ text: String) -> LoopbackReturn.Answer { LoopbackReturn.answer(Data(text.utf8)) }
        let next = try #require(AddressInput.destination("https://auth.example/done"))
        #expect(
            answer("HTTP/1.1 302 Found\r\nlocation: https://auth.example/done\r\n\r\n") == .accepted(next: next))
        #expect(answer("HTTP/1.1 200 OK\r\n\r\n<p>Done</p>") == .accepted(next: nil))
        #expect(answer("HTTP/1.1 302 Found\r\nLocation: http://auth.example/done\r\n\r\n") == .accepted(next: nil))
        #expect(answer("HTTP/1.1 302 Found\r\nLocation: file:///etc/hosts\r\n\r\n") == .accepted(next: nil))
        #expect(answer("HTTP/1.1 200 OK\r\nLocation: https://auth.example/\r\n\r\n") == .accepted(next: nil))
        // A header in the reply’s text isn’t a header.
        #expect(answer("HTTP/1.1 302 Found\r\n\r\nLocation: https://auth.example/") == .accepted(next: nil))
        for text in ["", "SSH-2.0-Sample\r\n", "\u{0}\u{1}"] { #expect(answer(text) == .silent) }
    }

    /// A local app may send its header in any number of pieces.
    @Test func `A reply counts once its header is complete`() async throws {
        let text = "HTTP/1.1 302 Found\r\nServer: sample\r\nLocation: https://auth.example/done?step=2\r\n\r\n"
        let next = try #require(AddressInput.destination("https://auth.example/done?step=2"))
        func answer(_ pieces: [String]) async -> LoopbackReturn.Answer? {
            await LoopbackReturn.answer(
                AsyncStream { stream in
                    for piece in pieces { stream.yield(Data(piece.utf8)) }
                    stream.finish()
                })
        }
        for cut in 1..<text.utf8.count {
            let middle = text.utf8.index(text.startIndex, offsetBy: cut)
            #expect(await answer([String(text[..<middle]), String(text[middle...])]) == .accepted(next: next))
        }
        #expect(await answer(text.unicodeScalars.map { String($0) }) == .accepted(next: next))
        // An app that closes early took the code, but half an address leads nowhere.
        #expect(await answer(["HTTP/1.1 302 Found\r\nLocation: https://auth.example/do"]) == .accepted(next: nil))
        #expect(await answer(["HTTP/1.1 302 Found\r\nLocation: https://auth.example/\r\n"]) == .accepted(next: nil))
        #expect(await answer([]) == nil)
        #expect(await answer(["SSH-2.0-Sample\r\n"]) == .silent)
    }

    // MARK: Asking the person

    private func waitingPage() throws -> PageNavigation {
        let page = FakePage.website().navigation
        page.loopback = LoopbackReturn(try Self.request())
        page.handOver = { _, _ in
            Issue.record("Nothing may be sent without a yes")
            return .silent
        }
        return page
    }

    @Test func `A question names the original site and a refusal sends nothing and ends the offer`() throws {
        let page = try waitingPage()
        let url = try #require(URL(string: Self.returned))
        #expect(!page.returnToLocalApp(try #require(URL(string: "http://localhost:1455/")), open: nil))
        #expect(page.panels.question == nil)
        #expect(page.returnToLocalApp(url, open: nil))
        let item = try #require(page.panels.question)
        #expect(item.kind == .localApp && item.site == "auth.example" && item.message == "localhost:54545")
        // A repeated redirect keeps the first question.
        #expect(page.returnToLocalApp(url, open: nil))
        #expect(page.panels.question == item)
        page.panels.finish(item, value: nil)
        #expect(page.signInReturn == .declined && page.loopback == nil)
        #expect(!page.returnToLocalApp(url, open: nil) && page.panels.question == nil)
    }

    @Test(arguments: [false, true])
    func `Agreeing sends the exact return once`(answers: Bool) async throws {
        let page = try waitingPage()
        let url = try #require(URL(string: Self.returned))
        var sent: [URL] = []
        page.handOver = { _, url in
            sent.append(url)
            return answers ? .accepted(next: nil) : .silent
        }
        #expect(page.returnToLocalApp(url, open: nil))
        page.panels.finish(try #require(page.panels.question), value: "")
        try await wait { page.signInReturn != nil }
        #expect(page.signInReturn == (answers ? .delivered : .unanswered))
        #expect(sent == [url])
        #expect(!page.returnToLocalApp(url, open: nil))
    }

    @Test(arguments: [false, true])
    func `Only an ordinary tab opens the secure page that the app names`(signIn: Bool) async throws {
        let page = try waitingPage()
        let next = try #require(AddressInput.destination("https://auth.example/done"))
        page.handOver = { _, _ in .accepted(next: next) }
        if signIn { page.finishAuthentication = { _ in false } }
        var opened: [WebAddress] = []
        #expect(page.returnToLocalApp(try #require(URL(string: Self.returned)), open: { opened.append($0) }))
        page.panels.finish(try #require(page.panels.question), value: "")
        try await wait { page.signInReturn != nil || !opened.isEmpty }
        #expect(opened == (signIn ? [] : [next]))
        #expect(page.signInReturn == (signIn ? .delivered : nil))
    }

    #if !PLUME_STORE
        /// The kill switch leaves this Mac’s own addresses alone.
        ///
        /// A space that sends them through its proxy too can’t reach the app.
        @Test(arguments: [false, true])
        func `A space that proxies local addresses keeps the answer from the app`(proxied: Bool) async throws {
            let page = try waitingPage()
            let endpoint = ProxyEndpoint(name: "Offline", scheme: .http, host: "127.0.0.1", port: 9)
            var rules = ProxyConfigurationSet()
            let space = UUID()
            rules.manualKillSwitch = !proxied
            rules.endpoints = [endpoint]
            rules.spaces[space] = SpaceProxyConfig(
                mode: .allTraffic, defaultEndpointID: endpoint.id, bypassLocalhost: !proxied)
            page.proxySpaceID = space
            let controller = ProxyController(initial: rules)
            page.proxyController = controller
            if !proxied { page.handOver = { _, _ in .accepted(next: nil) } }
            #expect(page.returnToLocalApp(try #require(URL(string: Self.returned)), open: nil))
            page.panels.finish(try #require(page.panels.question), value: "")
            try await wait { page.signInReturn != nil }
            #expect(page.signInReturn == (proxied ? .blocked : .delivered))
        }
    #endif

    @Test func `A closed or replaced page drops an approved answer that is still on its way`() async throws {
        let page = try waitingPage()
        var reply: CheckedContinuation<LoopbackReturn.Answer, Never>?
        page.handOver = { _, _ in await withCheckedContinuation { reply = $0 } }
        #expect(page.returnToLocalApp(try #require(URL(string: Self.returned)), open: { _ in Issue.record("Stale") }))
        page.panels.finish(try #require(page.panels.question), value: "")
        try await wait { reply != nil }
        page.reset()
        reply?.resume(returning: .accepted(next: AddressInput.destination("https://auth.example/done")))
        for _ in 0..<20 { await Task.yield() }
        #expect(page.signInReturn == nil)
    }

    // MARK: Engines

    /// A server redirect after another account provider arrives while its page still loads.
    ///
    /// Cancelling it once looked like a failed page, which cleared the question and counted as a refusal.
    @Test(arguments: [false, true], [("WebKitErrorDomain", 102), (NSURLErrorDomain, NSURLErrorCancelled)])
    func `A redirect during a load keeps the question open`(displayed: Bool, error: (String, Int)) async throws {
        let address = try #require(AddressInput.destination("auth.example/start"))
        let html = "<a href='\(Self.returned.replacing("&", with: "&amp;"))'>Continue</a>"
        // WebKit supplies the action from a page of its own.
        let source = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let capture = Capture()
        source.loadSimulatedRequest(URLRequest(url: address.url), responseHTML: html)
        try await wait { !source.isLoading && source.url == address.url }
        source.navigationDelegate = capture
        _ = try await source.evaluateJavaScript("document.querySelector('a').click()", contentWorld: .defaultClient)
        try await wait { capture.action != nil }
        let action = try #require(capture.action)

        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { engine.close() }
        engine.status.finishAuthentication = { _ in false }
        engine.status.loopback = LoopbackReturn(try Self.request())
        var sent = 0
        engine.status.handOver = { _, _ in
            sent += 1
            return .accepted(next: nil)
        }
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        if displayed { try await wait { outcomes == [true] } }
        let before = outcomes
        view.navigationDelegate = nil
        let provider = try #require(URL(string: "https://provider.example/return"))
        let navigation = view.loadSimulatedRequest(URLRequest(url: provider), responseHTML: "<p>Offline</p>")
        engine.webView(view, didStartProvisionalNavigation: navigation)
        #expect(await engine.webView(view, decidePolicyFor: action) == .cancel)
        let question = try #require(engine.status.panels.question)
        #expect(question.kind == .localApp && question.site == "auth.example")
        engine.webView(
            view, didFailProvisionalNavigation: navigation, withError: NSError(domain: error.0, code: error.1))
        // A first page that failed would say so after a short wait for a replacement.
        try await Task.sleep(for: .milliseconds(400))
        #expect(engine.status.panels.question == question)
        #expect(engine.status.signInReturn == nil && engine.status.failure == nil && !engine.status.failed)
        #expect(!engine.status.isLoading && outcomes == before && sent == 0)
        engine.status.panels.finish(question, value: "")
        try await wait { engine.status.signInReturn != nil }
        #expect(engine.status.signInReturn == .delivered && sent == 1)
    }

    #if !PLUME_STORE
        /// Chromium reports the stopped address first, then an aborted load for it.
        @Test(arguments: [false, true])
        func `Chromium asks about the blocked local address and ignores its aborted load`(waiting: Bool) async throws {
            let start = try #require(WebAddress(try Self.request()))
            let request = PageRestoration(address: start, engine: .chromium)
            let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: request)
            let model = BrowserModel(engine: engine, restoration: request)
            defer { model.close() }
            // The view stays outside a window, so the engine never starts and nothing leaves this Mac.
            _ = model.open()
            if waiting { model.navigation.loopback = LoopbackReturn(start.url) }
            func receive(_ operation: String, _ fill: (inout XPCDictionary) -> Void) {
                var message = XPCDictionary()
                fill(&message)
                engine.receive(operation, ChromiumEvent(ChromiumSnapshot(message)))
            }
            receive("blocked") {
                $0["reason"] = "insecure"
                $0["url"] = Self.returned
            }
            #expect((model.navigation.panels.question?.kind == .localApp) == waiting)
            guard waiting else { return }
            receive(ChromiumMessage.failure) {
                $0["code"] = Int64(-3)
                $0["url"] = start.url.absoluteString
            }
            try await Task.sleep(for: .milliseconds(400))
            #expect(model.navigation.panels.question?.kind == .localApp)
            #expect(model.phase == .loading && model.navigation.failure == nil)
        }
    #endif
}
