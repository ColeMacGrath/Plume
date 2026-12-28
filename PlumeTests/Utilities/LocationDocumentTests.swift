import Foundation
import Testing
import WebKit

@testable import Plume

/// Checks that WebKit never grants location itself and that ending access leaves the page alone.
@MainActor struct LocationDocumentTests {
    private final class Presenter: DeviceDelegate {
        var requests = 0
        func prepareLocation() async -> Bool { true }
        func request(_ request: DeviceRequest, on page: PageNavigation, reply: @escaping (Bool) -> Void) {
            requests += 1
            page.authorize(request)
            reply(true)
        }
        func cancel(_ page: PageNavigation) {}
    }

    /// The page still asks through ``LocationBridge``.
    @available(macOS 27, *)
    @Test func `WebKit's own location requests are refused without a question`() async throws {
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
        let (main, embedded) = try await DocumentFrames.capture(in: view)
        try #require(embedded.securityOrigin.host == site.authority)
        let presenter = Presenter()
        engine.status.devices = presenter
        engine.status.location = .web(site, secure: true)
        engine.status.canAnswer = { true }
        let origin = main.securityOrigin
        #if !PLUME_STORE
            var legacy: [WKPermissionDecision] = []
            engine.denyLegacyLocation(view, origin: origin, frame: main) { legacy.append($0) }
            #expect(legacy == [.deny])
        #endif

        for frame in [main, embedded] {
            #expect(await engine.webView(view, requestGeolocationPermissionFor: origin, initiatedBy: frame) == .deny)
        }
        #expect(presenter.requests == 0)
        #expect(engine.status.locationSite == nil)
    }

    @Test(arguments: [nil, PageFailure.terminated, .certificate])
    func `Ending location keeps the document, and a failure keeps its own reason`(reason: PageFailure?) async throws {
        let engine = WebKitPage()
        var ready: Bool?
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        defer { engine.close() }
        let limit = ContinuousClock.now + .seconds(10)
        while ready == nil, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready == true)
        _ = try await view.callAsyncJavaScript("window.draft = 'unsent'", contentWorld: .page)
        let site = "birds.example"
        let page = engine.status
        page.location = .web(try #require(AddressInput.destination(site)), secure: true)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: site, frame: site, embedded: false, resource: .location))
        page.authorize(request)
        try #require(page.locationSite == site)
        switch reason {
        case .terminated: engine.webViewWebContentProcessDidTerminate(view)
        case .certificate: engine.webView(view, didFail: nil, withError: URLError(.serverCertificateUntrusted))
        default: page.revokeLocation()
        }
        #expect(page.locationSite == nil)
        #if os(iOS)
            // iOS ends hidden pages to get memory back, so Plume opens them again instead of showing an error.
            let reason = reason == .terminated ? nil : reason
        #endif
        #expect(page.failure == reason)
        #expect(ready == (reason == nil))
        guard reason == nil else { return }
        #expect(engine.open { _ in } === view)
        let draft = try await view.callAsyncJavaScript("return window.draft", contentWorld: .page)
        #expect(draft as? String == "unsent")
    }
}
