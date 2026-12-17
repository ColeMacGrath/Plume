import Foundation
import Testing
import WebKit

@testable import Plume

/// Checks that taking back location drops the live page without loading another site.
@MainActor struct LocationDocumentTests {
    private final class Frames: NSObject, WKScriptMessageHandler {
        var main: WKFrameInfo?
        var embedded: WKFrameInfo?

        func userContentController(
            _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
        ) {
            if message.frameInfo.isMainFrame { main = message.frameInfo } else { embedded = message.frameInfo }
        }
    }

    private final class Presenter: DeviceDelegate {
        var beforeReply: (() -> Void)?
        var requests = 0
        func prepareLocation() async -> Bool { true }
        func request(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void) {
            requests += 1
            page.authorize(request)
            beforeReply?()
            reply(true)
        }
        func cancel(_ page: PageNavigation) {}
    }

    @available(macOS 27, *)
    @Test func `The engine denies same site subframes legacy requests and late main frame replies`() async throws {
        let site = try #require(AddressInput.destination("birds.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: site), simulated: "<body>Birds</body>")
        engine.status.scripts = ScriptPolicy()
        var ready: Bool?
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        defer { engine.close() }
        let limit = ContinuousClock.now + .seconds(10)
        while ready == nil, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready == true)
        try #require(engine.status.runningScripts)
        let frames = Frames()
        let controller = view.configuration.userContentController
        controller.add(frames, name: "fixture")
        defer { controller.removeScriptMessageHandler(forName: "fixture") }
        _ = try await view.callAsyncJavaScript(
            """
            window.webkit.messageHandlers.fixture.postMessage(1);
            const child = document.createElement('iframe');
            document.body.append(child);
            const script = child.contentDocument.createElement('script');
            script.textContent = 'window.webkit.messageHandlers.fixture.postMessage(2)';
            child.contentDocument.body.append(script);
            """, contentWorld: .page)
        let until = ContinuousClock.now + .seconds(5)
        while (frames.main == nil || frames.embedded == nil), .now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        let main = try #require(frames.main)
        let embedded = try #require(frames.embedded)
        try #require(embedded.securityOrigin.host == site.authority)
        try #require(embedded.securityOrigin.protocol == "https")
        let presenter = Presenter()
        engine.status.devices = presenter
        engine.status.location = .web(site, secure: true)
        engine.status.canAnswer = { true }
        let origin = main.securityOrigin
        var legacy: [WKPermissionDecision] = []
        engine.denyLegacyLocation(view, origin: origin, frame: main) { legacy.append($0) }
        #expect(legacy == [.deny])
        #expect(await engine.webView(view, requestGeolocationPermissionFor: origin, initiatedBy: embedded) == .deny)
        #expect(presenter.requests == 0)
        #expect(await engine.webView(view, requestGeolocationPermissionFor: origin, initiatedBy: main) == .grant)
        #expect(presenter.requests == 1)
        engine.status.replacedDocument()
        presenter.beforeReply = { engine.webView(view, didStartProvisionalNavigation: nil) }
        #expect(await engine.webView(view, requestGeolocationPermissionFor: origin, initiatedBy: main) == .deny)
        #expect(presenter.requests == 2)
    }

    @Test(arguments: [PageFailure.locationEnded, .terminated, .certificate])
    func `Closing a location document releases its view and preserves the recovery reason`(reason: PageFailure)
        async throws
    {
        let engine = WebKitPage()
        var ready: Bool?
        weak let view = engine.open { ready = $0 } as? WKWebView
        let limit = ContinuousClock.now + .seconds(10)
        while ready == nil, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready == true)
        try #require(view != nil)
        let site = "birds.example"
        let page = engine.status
        page.location = .web(try #require(AddressInput.destination(site)), secure: true)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: site, frame: site, embedded: false, resource: .location))
        page.authorize(request)
        try #require(page.locationSite == site)
        if let view {
            switch reason {
            case .terminated: engine.webViewWebContentProcessDidTerminate(view)
            case .certificate: engine.webView(view, didFail: nil, withError: URLError(.serverCertificateUntrusted))
            default: page.revokeLocation()
            }
        }
        #expect(page.locationSite == nil)
        #expect(page.failure == reason)
        #expect(page.retryAddress == nil)
        #expect(ready == false)
        let end = ContinuousClock.now + .seconds(5)
        while view != nil, .now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(view == nil)
    }
}
