import Foundation
import Testing
import WebKit

@testable import Plume

/// Exercises real pages without accessing the network.
@MainActor struct PageEngineTests {
    @Test(arguments: [false, true])
    func `History skips restoration and includes explicit new tabs and subsequent pages`(child: Bool) async throws {
        let initial = try #require(AddressInput.destination("example.com/start"))
        let engine = WebKitPage(restoration: PageRestoration(address: initial), simulated: "<title>First</title>")
        defer { engine.close() }
        engine.status.recordInitialVisit = child
        var visits: [WebAddress] = []
        engine.status.onVisit = { address, _ in visits.append(address) }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(visits == (child ? [initial] : []))
        ready = false
        let next = try #require(AddressInput.destination("example.com/next"))
        view.loadSimulatedRequest(URLRequest(url: next.url), responseHTML: "<title>Next</title>")
        let nextDeadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < nextDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(visits == (child ? [initial, next] : [next]))
        engine.webViewWebContentProcessDidTerminate(view)
        engine.close()
        engine.webView(view, didFinish: nil)
        #expect(visits == (child ? [initial, next] : [next]))
    }

    @Test func `A saved document loads once and releases its view on close`() async throws {
        let engine = WebKitPage()
        engine.status.onVisit = { _, _ in Issue.record("The offline article cannot be a visit") }
        weak var released: WKWebView?
        do {
            var result: Bool?
            let view = try #require(engine.open { result = $0 } as? WKWebView)
            released = view
            #expect(engine.open { _ in Issue.record("Repeated open replaced the callback") } === view)
            let deadline = ContinuousClock.now + .seconds(10)
            while (result == nil || view.title != "Flight feathers") && .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(result == true)
            #expect(view.title == "Flight feathers")
            let agent = try await view.evaluateJavaScript("navigator.userAgent", in: nil, contentWorld: .defaultClient)
            let value = try #require(agent as? String)
            #expect(value.contains("Version/") && value.contains("Safari/") && !value.contains("Plume"))
            try #require(view.loadHTMLString("<title>Replacement</title>", baseURL: nil) != nil)
            let end = ContinuousClock.now + .seconds(5)
            while view.isLoading && .now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(!view.isLoading)
            #expect(view.title == "Flight feathers")
            #expect(result == true)
            engine.close()
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while released != nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(released == nil)
    }

    @Test func `A refused load reports failure and closes its gate`() async throws {
        let engine = WebKitPage(start: { _, _ in nil })
        defer { engine.close() }
        var results: [Bool] = []
        let view = try #require(engine.open { results.append($0) } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while results.isEmpty && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(results == [false])
        try #require(view.loadHTMLString("<title>Unexpected</title>", baseURL: nil) != nil)
        let rejectionDeadline = ContinuousClock.now + .seconds(3)
        while view.isLoading && .now < rejectionDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!view.isLoading)
        #expect(view.title != "Unexpected")
        #expect(results == [false])
    }

    @Test func `A lost process fails only its own page and stale callbacks are ignored`() throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var results: [Bool] = []
        let first = try #require(engine.open { results.append($0) } as? WKWebView)
        engine.webViewWebContentProcessDidTerminate(first)
        engine.webView(first, didFinish: nil)
        #expect(results == [false])
        engine.close()
        let second = try #require(engine.open { results.append($0) } as? WKWebView)
        engine.webView(first, didFinish: nil)
        engine.webViewWebContentProcessDidTerminate(first)
        engine.webView(first, didFail: nil, withError: URLError(.cancelled))
        #expect(results == [false])
        engine.webViewWebContentProcessDidTerminate(second)
        #expect(results == [false, false])
    }

    @Test func `Opening a document isolates its data and blocks active content`() throws {
        let engine = WebKitPage()
        defer { engine.close() }
        let view = try #require(engine.open { _ in } as? WKWebView)
        let settings = view.configuration
        #expect(!settings.websiteDataStore.isPersistent)
        #expect(settings.preferences.isFraudulentWebsiteWarningEnabled)
        #expect(settings.upgradeKnownHostsToHTTPS)
        #expect(settings.showsSystemScreenTimeBlockingView)
        #expect(!settings.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(!settings.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!settings.allowsAirPlayForMediaPlayback)
        #expect(settings.mediaTypesRequiringUserActionForPlayback == .all)
        #expect(settings.userContentController.userScripts.isEmpty)
        #expect(settings.webExtensionController == nil)
        #expect(!view.isInspectable)
        engine.close()
        let next = try #require(engine.open { _ in } as? WKWebView)
        #expect(next.configuration.websiteDataStore !== settings.websiteDataStore)
    }
}
