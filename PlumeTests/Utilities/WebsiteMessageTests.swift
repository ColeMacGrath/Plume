import Foundation
import Testing
import WebKit
@testable import Plume

/// Uses isolated scripts on simulated content to exercise WebKit's actual dialog callbacks.
@MainActor struct WebsiteMessageTests {
    @Test func `A file request requires the original secure main document and stops before redirects`() async throws {
        let address = try #require(AddressInput.destination("birds.example/"))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: "<body>Test</body>")
        defer { engine.close() }
        let page = engine.status
        page.scripts = ScriptPolicy()
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let limit = ContinuousClock.now + .seconds(8)
        while !ready, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let (main, embedded) = try await DocumentFrames.capture(in: view)
        try #require(main.securityOrigin.host == embedded.securityOrigin.host)
        page.canAnswer = { true }
        #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
        page.location = .web(address, secure: true)
        let site = try #require(engine.uploadSite(view, frame: main, directories: false))
        #expect(site == "birds.example")
        #expect(engine.uploadSite(view, frame: main, directories: true) == nil)
        #expect(engine.uploadSite(view, frame: embedded, directories: false) == nil)
        page.location = .web(try #require(AddressInput.destination("birds.example/other")), secure: true)
        #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
        page.location = .web(address, secure: true)
        let selected = URL.temporaryDirectory.appending(path: "chosen")
        var released = [URL]()
        var stopped = false
        page.releaseFile = { released.append($0) }
        page.pickFiles = { [weak engine] _, _, _ in
            engine?.webView(view, didStartProvisionalNavigation: nil)
            stopped = Task.isCancelled
            return [selected]
        }
        let window = NSWindow()
        let result: [URL]? = await withCheckedContinuation { reply in
            page.selectFiles(in: window, site: site, multiple: false) { reply.resume(returning: $0) }
        }
        #expect(stopped)
        #expect(result == nil)
        #expect(released == [selected])
        #expect(engine.uploadSite(view, frame: main, directories: false) == nil)
    }

    @Test(arguments: ["alert", "confirm", "prompt"])
    func `WebKit receives the answer and a repeated question is declined`(kind: String) async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: "<p>Question</p>")
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(6)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(!view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        // A simulated request has no TLS connection or key window.
        engine.status.location = .web(address, secure: true)
        engine.status.canAnswer = { true }
        let panels = engine.status.panels
        let script =
            switch kind {
            case "alert": "alert('Question'); 'done'"
            case "confirm": "String(confirm('Question'))"
            default: "prompt('Question','sample')"
            }
        let evaluation = Task { @MainActor in
            try await view.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String
        }
        defer { evaluation.cancel() }
        let questionDeadline = ContinuousClock.now + .seconds(6)
        while panels.question == nil && .now < questionDeadline { try await Task.sleep(for: .milliseconds(10)) }
        let question = try #require(panels.question)
        #expect(question.site == "birds.example")
        #expect(question.message == "Question")
        let expected: PageQuestion.Kind = kind == "alert" ? .alert : kind == "confirm" ? .confirm : .prompt("sample")
        #expect(question.kind == expected)
        panels.finish(question, value: "answer")
        let result = try await evaluation.value
        #expect(result == (kind == "alert" ? "done" : kind == "confirm" ? "true" : "answer"))
        var repeated: Bool?
        let attempt = Task { @MainActor in
            repeated =
                try await view.evaluateJavaScript("confirm('Again')", in: nil, contentWorld: .defaultClient) as? Bool
        }
        defer {
            attempt.cancel()
            panels.cancel()
        }
        let end = ContinuousClock.now + .seconds(3)
        while repeated == nil && panels.question == nil && .now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(panels.question == nil)
        #expect(repeated == false)
    }

    @Test func `A new window link stays blocked until a native click`() async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let html = """
            <a id="related" target="_blank" href="https://notes.example/field">Notes</a>
            """
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(6)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let page = engine.status
        page.location = .web(address, secure: true)
        page.canAnswer = { true }
        _ = try await view.evaluateJavaScript(
            "document.getElementById('related').click()", in: nil, contentWorld: .defaultClient)
        let popupDeadline = ContinuousClock.now + .seconds(6)
        while page.panels.popup == nil && .now < popupDeadline { try await Task.sleep(for: .milliseconds(10)) }
        let offer = try #require(page.panels.popup)
        #expect(offer.site == "birds.example")
        #expect(offer.destination.url.absoluteString == "https://notes.example/field")
        #expect(view.url == url)
        #expect(!view.canGoBack)
        #expect(page.panels.take(offer, on: page) == nil)
        page.panels.permit(offer.site)
        #expect(page.panels.take(offer, on: page) == offer.destination)
        #expect(view.url == url)
    }
}
