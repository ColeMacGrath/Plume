import Foundation
import Testing
import WebKit

@testable import Plume

/// Checks that taking back location drops the live page without loading another site.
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
        var legacy: [WKPermissionDecision] = []
        engine.denyLegacyLocation(view, origin: origin, frame: main) { legacy.append($0) }
        #expect(legacy == [.deny])
        for frame in [main, embedded] {
            #expect(await engine.webView(view, requestGeolocationPermissionFor: origin, initiatedBy: frame) == .deny)
        }
        #expect(presenter.requests == 0)
        #expect(engine.status.locationSite == nil)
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
