import Foundation
import Testing
import WebKit

@testable import Plume

/// Tests the boundary between navigation requests and committed content.
@MainActor struct NavigationTests {
    private final class LeaveDecision: NSObject, WKNavigationDelegate {
        let engine: WebKitPage
        var decision: WKNavigationActionPolicy?

        init(_ engine: WebKitPage) { self.engine = engine }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            decision = await engine.webView(view, decidePolicyFor: action)
            return .cancel
        }
    }

    @Test(arguments: ["open", "closed", "oversized", "absent"])
    func `Ordinary navigation and Instant Back respect drafts inside components`(mode: String) async throws {
        let address = try #require(AddressInput.destination("example.com/notes"))
        let html =
            switch mode {
            case "absent": "<title>Empty</title>"
            case "oversized": String(repeating: "<br>", count: 50_001)
            default: "<div><template shadowrootmode='\(mode)'><textarea>Draft</textarea></template></div>"
            }
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let loadDeadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < loadDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let item = try #require(view.backForwardList.currentItem)
        // A detached page cannot present the question, so a possible draft must cancel the move.
        let allowed = mode == "absent"
        #expect(await engine.webView(view, shouldGoTo: item, willUseInstantBack: true) == allowed)
        let decision = LeaveDecision(engine)
        view.navigationDelegate = decision
        let next = try #require(URL(string: "https://example.com/next"))
        view.loadSimulatedRequest(URLRequest(url: next), responseHTML: "<p>Next</p>")
        let policyDeadline = ContinuousClock.now + .seconds(10)
        while decision.decision == nil && .now < policyDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(decision.decision == (allowed ? .allow : .cancel))
        #expect(view.url == address.url)
    }

    @Test func `A first document that fails after commit ends the loading screen`() throws {
        var request: WKNavigation?
        let engine = WebKitPage { view, html in
            request = view.loadHTMLString(html, baseURL: nil)
            return request
        }
        defer { engine.close() }
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        let navigation = try #require(request)
        // Simulate the published location between the initial commit and completion.
        engine.status.location = .local
        engine.webView(view, didFail: navigation, withError: URLError(.networkConnectionLost))
        #expect(outcomes == [false])
        #expect(engine.status.location == .empty)
        #expect(engine.status.progress == nil)
    }

    @Test(arguments: [
        "about:blank", "javascript:void(0)", "data:text/plain,example", "file:///example",
        "mailto:test@example.com", "other://example.com", "https://other.example@example.com",
        "http://example.com", "blob:https://example.com/sample",
    ])
    func `Links and redirects cannot replace the top page with an unsafe destination`(input: String) throws {
        let url = try #require(URL(string: input))
        #expect(!NavigationPolicy.allows(url, mainFrame: true, allowsLocal: false))
    }

    @Test func `A popup cannot claim an address even when the destination is HTTPS`() throws {
        let url = try #require(URL(string: "https://example.com/"))
        #expect(!NavigationPolicy.allows(url, mainFrame: nil, allowsLocal: true))
        #expect(NavigationPolicy.allows(url, mainFrame: true, allowsLocal: false))
        #expect(NavigationPolicy.allows(url, mainFrame: false, allowsLocal: false))
    }

    @Test func `Blank frames are limited to embedded content and the local load`() throws {
        let blank = try #require(URL(string: "about:blank"))
        #expect(NavigationPolicy.allows(blank, mainFrame: false, allowsLocal: false))
        #expect(NavigationPolicy.allows(blank, mainFrame: true, allowsLocal: true))
        #expect(!NavigationPolicy.allows(blank, mainFrame: nil, allowsLocal: true))
        #expect(!NavigationPolicy.allows(nil, mainFrame: true, allowsLocal: true))
    }

    @Test func `Only an HTTPS document with trust and no mixed content can be secure`() throws {
        let url = try #require(URL(string: "https://example.com/"))
        let address = try #require(WebAddress(url))
        for trusted in [false, true] {
            for encrypted in [false, true] {
                #expect(
                    PageLocation.committed(url, trusted: trusted, encrypted: encrypted)
                        == .web(address, secure: trusted && encrypted))
            }
        }
        let plain = try #require(URL(string: "http://example.com/"))
        let insecure = try #require(WebAddress(plain))
        #expect(PageLocation.committed(plain, trusted: true, encrypted: true) == .web(insecure, secure: false))
        #expect(PageLocation.committed(nil, trusted: true, encrypted: true) == .empty)
    }

    @Test(arguments: [false, true])
    func `Stop does not report a failed navigation`(afterCommit: Bool) async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let url = try #require(URL(string: "https://example.com/"))
        let request = view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Saved</p>")
        engine.webView(view, didStartProvisionalNavigation: request)
        #expect(engine.status.isLoading)
        engine.perform(.stop)
        if afterCommit {
            engine.webView(view, didFail: request, withError: URLError(.cancelled))
        } else {
            engine.webView(view, didFailProvisionalNavigation: request, withError: URLError(.cancelled))
        }
        #expect(!engine.status.isLoading)
        #expect(!engine.status.failed)
        #expect(loaded)
    }

    @Test func `Back and forward within one document update the address without a pending load`() async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let base = try #require(URL(string: "https://example.com/"))
        let section = try #require(URL(string: "https://example.com/#section"))
        loaded = false
        view.loadSimulatedRequest(
            URLRequest(url: base), responseHTML: "<a href='#section'>Go</a><p id='section'>Saved</p>")
        let pageDeadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < pageDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        _ = try await view.evaluateJavaScript(
            "document.querySelector('a').click()", in: nil, contentWorld: .defaultClient)
        let anchorDeadline = ContinuousClock.now + .seconds(10)
        while view.url != section && .now < anchorDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(view.url == section)
        for (command, url) in [(PageCommand.back, base), (.forward, section)] {
            if command == .forward {
                let forwardDeadline = ContinuousClock.now + .seconds(10)
                while !engine.status.canGoForward && .now < forwardDeadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(engine.status.canGoForward)
            }
            engine.perform(command)
            let moveDeadline = ContinuousClock.now + .seconds(10)
            while view.url != url && .now < moveDeadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(view.url == url)
            #expect(!engine.status.failed)
            #expect(!engine.status.isLoading)
            #expect(engine.status.location == PageLocation.committed(url, trusted: false, encrypted: false))
        }
    }

    @Test func `A slow provisional request cannot change the previous site or its trust`() async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        #expect(view.allowsBackForwardNavigationGestures)
        #expect(view.configuration.defaultWebpagePreferences.preferredHTTPSNavigationPolicy == .errorOnFailure)
        let url = try #require(URL(string: "https://current.example/"))
        let other = try #require(URL(string: "https://next.example/"))
        let document = "<title>other.example</title><p>Saved document</p>"
        loaded = false
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: document)
        let commitDeadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < commitDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let original = try #require(WebAddress(url))
        #expect(engine.status.location == .web(original, secure: false))
        let pending = view.loadSimulatedRequest(URLRequest(url: other), responseHTML: document)
        engine.webView(view, didStartProvisionalNavigation: pending)
        #expect(engine.status.location == .web(original, secure: false))
        engine.webView(view, didFailProvisionalNavigation: pending, withError: URLError(.timedOut))
        #expect(engine.status.failed)
        #expect(engine.status.location == .web(original, secure: false))
        engine.close()
        #expect(engine.status.location == .empty)
        #expect(engine.status.progress == nil)
    }
}
