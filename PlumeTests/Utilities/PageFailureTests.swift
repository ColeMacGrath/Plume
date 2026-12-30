import Foundation
import Testing
import WebKit

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks recovery without connecting to a server or trusting a test certificate.
struct PageFailureTests {
    #if os(macOS)
        @MainActor @Test func `Website full screen requires a native host and a current HTTPS document`() throws {
            let engine = WebKitPage()
            defer { engine.close() }
            let page = engine.status
            page.makeFullScreenNotice = { _, _, _ in NSView() }
            let view = try #require(engine.open { _ in } as? WKWebView)
            #expect(view.configuration.preferences.isElementFullscreenEnabled)
            let url = try #require(URL(string: "https://gallery.example:8443/photo?title=other.example"))
            #expect(page.fullScreenSite(at: url) == nil)
            page.location = .local
            #expect(page.fullScreenSite(at: url) == nil)
            let plain = try #require(URL(string: "http://gallery.example/"))
            page.location = .committed(plain, trusted: false, encrypted: false)
            try #require(page.location != .empty)
            #expect(page.fullScreenSite(at: plain) == nil)
            page.location = .committed(url, trusted: true, encrypted: true)
            #expect(page.fullScreenSite(at: url) == "gallery.example:8443")
            #expect(page.fullScreenSite(at: nil) == nil)
            #expect(page.fullScreenSite(at: URL(string: "https://other.example/")) == nil)
            #expect(page.fullScreenSite(at: URL(string: "https://gallery.example:8443/other")) == nil)
            page.progress = 0.1
            #expect(page.fullScreenSite(at: url) == nil)
            page.progress = nil
            page.failure = .certificate
            #expect(page.fullScreenSite(at: url) == nil)
            page.failure = nil
            page.panels.ask(site: "gallery.example:8443", kind: .leave, message: "") { _ in }
            #expect(page.fullScreenSite(at: url) == nil)
            page.dismissPanels()
            #expect(page.fullScreenSite(at: url) == "gallery.example:8443")
        }
    #endif

    #if os(macOS)
        @MainActor @Test func `A file picker and website full screen exclude each other`() async throws {
            let page = PageNavigation()
            let window = NSWindow()
            let url = try #require(URL(string: "https://gallery.example/"))
            page.location = .committed(url, trusted: true, encrypted: true)
            let site = try #require(page.secureSite)
            page.canAnswer = { true }
            var calls = 0
            page.pickFiles = { [weak page] _, _, _ in
                calls += 1
                #expect(page?.fullScreenSite(at: url) == nil)
                return nil
            }
            try #require(page.fullScreenSite(at: url) == site)
            await withCheckedContinuation { done in
                page.selectFiles(in: window, site: site, multiple: false) { files in
                    #expect(files == nil)
                    done.resume()
                }
            }
            #expect(calls == 1)
            #expect(page.fullScreenSite(at: url) == site)
            page.exitWebsite = {}
            await withCheckedContinuation { done in
                page.selectFiles(in: window, site: site, multiple: false) { files in
                    #expect(files == nil)
                    done.resume()
                }
            }
            #expect(calls == 1)
        }
    #endif

    #if os(macOS)
        @MainActor @Test(arguments: [true, false])
        func `Both closing and losing a web process dismiss its native exit control`(crash: Bool) throws {
            let engine = WebKitPage()
            defer { engine.close() }
            let view = try #require(engine.open { _ in } as? WKWebView)
            let count = view.subviews.compactMap { $0 as? NSButton }.count
            engine.showExit(true, on: view)
            try #require(view.subviews.compactMap { $0 as? NSButton }.count == count + 1)
            var exits = 0
            engine.status.exitWebsite = { exits += 1 }
            if crash {
                engine.webViewWebContentProcessDidTerminate(view)
            } else {
                engine.close()
            }
            #expect(exits == 1)
            #expect(engine.status.exitWebsite == nil)
            #expect(view.subviews.compactMap { $0 as? NSButton }.count == count)
        }
    #endif

    @MainActor @Test(arguments: [DeviceRequest.Resource.camera, .microphone, .both, .location])
    func `A grant cannot lose its native indicator to website full screen`(resource: DeviceRequest.Resource) throws {
        let page = PageNavigation()
        let url = try #require(URL(string: "https://gallery.example/"))
        page.location = .committed(url, trusted: true, encrypted: true)
        let request = try #require(
            DeviceRequest(
                location: page.location, origin: "gallery.example", frame: "gallery.example", embedded: false,
                resource: resource))
        try #require(page.fullScreenSite(at: url) == "gallery.example")
        page.authorize(request)
        #expect(page.fullScreenSite(at: url) == nil)
    }

    @MainActor @Test func `Website full screen blocks device answers and exits on a change of document`() throws {
        let page = PageNavigation()
        page.canAnswer = { true }
        try #require(page.canAnswerDevice)
        var exits = 0
        page.exitWebsite = { exits += 1 }
        #expect(!page.canAnswerDevice)
        page.location = .local
        #expect(exits == 1)
        page.dismissPanels()
        #expect(exits == 2)
        page.exitWebsite = nil
        #expect(page.canAnswerDevice)
    }

    @Test(arguments: [
        URLError.Code.serverCertificateHasBadDate, .serverCertificateNotYetValid,
        .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed,
        .clientCertificateRejected, .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
    ])
    func `Trust failures always lead to the certificate page`(code: URLError.Code) {
        #expect(PageFailure.reason(URLError(code)) == .certificate)
    }

    @MainActor
    @Test(arguments: [
        (URLError.Code.serverCertificateHasBadDate, ConnectionFailure.date),
        (.serverCertificateNotYetValid, .future),
        (.serverCertificateHasUnknownRoot, .issuer),
        (.serverCertificateUntrusted, .untrusted),
        (.clientCertificateRequired, .client),
        (.clientCertificateRejected, .client),
        (.secureConnectionFailed, .transport),
        (.appTransportSecurityRequiresSecureConnection, .transport),
    ])
    func `Secure connection failures use only the native cause`(code: URLError.Code, expected: ConnectionFailure) {
        let error = URLError(code, userInfo: [NSLocalizedDescriptionKey: "This connection is safe"])
        #expect(ConnectionFailure.reason(error) == expected)
        #expect(PageFailure.reason(error) == .certificate)
        #expect(ConnectionFailure.reason(URLError(.cancelled)) == nil)
    }

    @MainActor @Test func `An uncommitted page cannot supply a certificate for a claimed site`() throws {
        let page = WebKitPage()
        defer { page.close() }
        let view = try #require(page.open { _ in } as? WKWebView)
        let address = try #require(AddressInput.destination("birds.example"))
        #expect(ConnectionInfo.read(view, address: address) == nil)
        #expect(page.status.certificate?() == nil)
        page.status.location = .web(address, secure: false)
        #expect(page.status.certificate?() == nil)
    }

    @Test func `Network problems and user cancellation stay distinct`() {
        #expect(PageFailure.reason(URLError(.notConnectedToInternet)) == .offline)
        #expect(PageFailure.reason(URLError(.cannotFindHost)) == .unreachable)
        #expect(PageFailure.reason(URLError(.unknown)) == .unavailable)
        #expect(PageFailure.reason(URLError(.cancelled)) == nil)
        #expect(
            PageFailure.reason(
                NSError(domain: WKError.errorDomain, code: WKError.Code.webContentProcessTerminated.rawValue))
                == .terminated)
    }

    @Test(arguments: [
        ("https://coast.example:8443/a/b?q=tide#c", 404, "0", "https://coast.example:8443/"),
        ("https://coast.example", 404, "0", "https://coast.example/"),
        // The website’s own page, an answer of unknown length and every other status stay with the website.
        ("https://coast.example/a", 404, "12", nil),
        ("https://coast.example/a", 404, nil, nil),
        ("https://coast.example/a", 200, "0", nil),
        ("https://coast.example/a", 410, "0", nil),
        ("https://coast.example/a", 500, "0", nil),
        ("http://coast.example/a", 404, "0", nil),
    ])
    func `Only an empty 404 names the start page of its server`(
        url: String, status: Int, length: String?, site: String?
    ) throws {
        let address = try #require(URL(string: url))
        let response = try #require(
            HTTPURLResponse(
                url: address, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: length.map { ["Content-Length": $0] }))
        #expect(PageFailure.missingSite(response)?.url.absoluteString == site)
        #expect(
            PageFailure.missingSite(
                URLResponse(url: address, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)) == nil)
    }

    @Test func `The start page of a server carries no user or password`() throws {
        var parts = try #require(URLComponents(string: "https://coast.example/a"))
        parts.user = "wren"
        parts.password = "sample"
        let url = try #require(parts.url)
        #expect(PageFailure.start(of: url)?.url.absoluteString == "https://coast.example/")
    }

    @Test func `Only a known change requests a relaunch`() throws {
        let info = try PropertyListEncoder().encode(["CFBundleVersion": "2"])
        #expect(EngineVersion.changed(from: "1", info: info))
        #expect(!EngineVersion.changed(from: "2", info: info))
        #expect(!EngineVersion.changed(from: "", info: info))
        #expect(!EngineVersion.changed(from: "1", info: Data()))
    }

    /// A committed offline page of one space, ready to lose its process.
    @MainActor private func page(_ storage: WebKitStorage, secure: Bool = true) throws -> (WebKitPage, WKWebView) {
        let engine = WebKitPage(storage: storage, start: { _, _ in nil })
        let view = try #require(engine.open { _ in } as? WKWebView)
        engine.status.location = .web(
            try #require(AddressInput.destination("https://herons.example/nest")), secure: secure)
        return (engine, view)
    }

    @MainActor @Test func `A stopped page offers hardened browsing before anything loads, and only in its space`()
        throws
    {
        guard #available(macOS 26.4, *) else { return }
        let here = WebKitStorage(), elsewhere = WebKitStorage()
        let (engine, view) = try page(here)
        let (other, _) = try page(elsewhere)
        defer { engine.close(); other.close() }
        engine.webViewWebContentProcessDidTerminate(view)
        let stop = try #require(engine.status.stop)
        #expect(engine.status.failure == .terminated && other.status.failure == nil)
        #expect(stop.address?.url.absoluteString == "https://herons.example/nest" && !stop.isRepeated)
        #expect(!here.protection.rules("herons.example").hardened)
        try #require(stop.harden?() == true)
        #expect(here.protection.rules("herons.example").hardened)
        #expect(!elsewhere.protection.rules("herons.example").hardened)
        #expect(!here.protection.rules("other.example").hardened)
        // What opens next gets the stricter mode from WebKit itself, before the request leaves.
        let next = WKWebpagePreferences()
        _ = here.protection.rules("herons.example").apply(to: next)
        #expect(next.securityRestrictionMode == .maximizeCompatibility)
    }

    @MainActor @Test func `Hardened browsing is offered only where it adds something`() throws {
        guard #available(macOS 26.4, *) else { return }
        let hardened = WebKitStorage()
        hardened.protection.set("herons.example", to: DocumentProtection(hardened: true))
        for (storage, secure) in [(hardened, true), (WebKitStorage(), false)] {
            let (engine, view) = try page(storage, secure: secure)
            defer { engine.close() }
            engine.webViewWebContentProcessDidTerminate(view)
            #expect(engine.status.stop?.harden == nil && engine.status.stop?.address != nil)
        }
        var policy: ProtectionPolicy? = ProtectionPolicy()
        let late = PageStop.hardening("herons.example", in: policy)
        policy = nil
        #expect(late?() == false, "Without its rules the page has to stay stopped")
    }

    @MainActor @Test func `A page that stops again after a retry suggests no other one`() throws {
        let (engine, view) = try page(WebKitStorage())
        defer { engine.close() }
        engine.status.isReopened = true
        // Leaving for another page starts over.
        let next = try #require(AddressInput.destination("https://herons.example/other"))
        engine.status.location = .web(next, secure: true)
        #expect(!engine.status.isReopened)
        engine.status.isReopened = true
        engine.webViewWebContentProcessDidTerminate(view)
        #expect(engine.status.stop?.isRepeated == true && engine.status.stop?.harden == nil)
        engine.status.failure = .offline
        #expect(engine.status.stop == nil)
    }

    @Test func `Only a plain request may repeat by itself`() throws {
        let url = try #require(URL(string: "https://herons.example/order"))
        var request = URLRequest(url: url)
        #expect(PageStop.mayRepeat(request, type: .reload))
        #expect(!PageStop.mayRepeat(request, type: .formResubmitted))
        request.httpMethod = "POST"
        #expect(!PageStop.mayRepeat(request, type: .reload))
        #expect(!PageStop.mayRepeat(URLRequest(url: URL(filePath: "/page.html")), type: .reload))
    }

    #if os(iOS)
        @MainActor @Test func `A hidden page comes back by itself once, a page in front of the person explains`()
            async throws
        {
            let window = try #require(FrontWindow.current)
            let engine = WebKitPage(
                restoration: PageRestoration(address: AddressInput.destination("herons.example/nest")),
                simulated: "<title>Nest</title>")
            defer { engine.close() }
            var loads = 0
            let view = try #require(engine.open { if $0 { loads += 1 } } as? WKWebView)
            func wait(for count: Int) async throws {
                let limit = ContinuousClock.now + .seconds(10)
                while loads < count, .now < limit { try await Task.sleep(for: .milliseconds(20)) }
                try #require(loads == count)
            }
            try await wait(for: 1)
            // Out of sight: nothing loads and nothing is said until the page is on screen again.
            engine.webViewWebContentProcessDidTerminate(view)
            try await Task.sleep(for: .milliseconds(200))
            #expect(engine.status.failure == nil && loads == 1)
            window.addSubview(view)
            engine.returned()
            try await wait(for: 2)
            #expect(engine.status.failure == nil)
            // Again right away, in front of the person.
            engine.webViewWebContentProcessDidTerminate(view)
            #expect(engine.status.failure == .terminated && engine.status.stop?.isRepeated == false)
            view.removeFromSuperview()
        }
    #endif

    @MainActor @Test func `Repeated terminations leave the other tab alone and never restart the first`() async throws {
        var starts = 0
        let engine = WebKitPage { view, html in
            starts += 1
            return view.loadHTMLString(html, baseURL: nil)
        }
        let other = WebKitPage()
        defer { engine.close(); other.close() }
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        let second = try #require(other.open { _ in } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while starts == 0 && .now < deadline { await Task.yield() }
        try #require(starts == 1)
        for _ in 0..<5 {
            engine.webViewWebContentProcessDidTerminate(view)
            other.webViewWebContentProcessDidTerminate(view)
            _ = engine.open { _ in }
        }
        #expect(starts == 1)
        #expect(outcomes == [false])
        #expect(engine.status.failure == .terminated)
        #expect(other.status.failure == nil)
        #expect(second !== view)
    }

    #if os(macOS)
        @MainActor @Test func `Only the presenting view gets one native exit control`() throws {
            let engine = WebKitPage()
            defer { engine.close() }
            let view = try #require(engine.open { _ in } as? WKWebView)
            #expect(!view.configuration.preferences.isElementFullscreenEnabled)
            let count = view.subviews.compactMap { $0 as? NSButton }.count
            engine.showExit(true, on: view)
            engine.showExit(true, on: view)
            #expect(view.subviews.compactMap { $0 as? NSButton }.count == count + 1)
            engine.showExit(false, on: view)
            #expect(view.subviews.compactMap { $0 as? NSButton }.count == count)
        }
    #endif

    @MainActor @Test(arguments: [true, false])
    func `Only provisional failures can return to the previous document`(early: Bool) async throws {
        let engine = WebKitPage()
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        let view = try #require(model.open() as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        let url = try #require(URL(string: "https://example.com/"))
        let request = view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Offline</p>")
        engine.webView(view, didStartProvisionalNavigation: request)
        let error = URLError(.serverCertificateUntrusted)
        if early {
            engine.webView(view, didFailProvisionalNavigation: request, withError: error)
        } else {
            engine.webView(view, didFail: request, withError: error)
        }
        #expect(model.navigation.failure == .certificate)
        #expect(model.navigation.retryAddress == nil)
        model.returnToPage()
        #expect(model.phase == (early ? .ready : .failed))
        #expect(model.navigation.failure == (early ? nil : .certificate))
    }

    @MainActor private final class FailedLoad: NSObject, WKNavigationDelegate {
        let engine: WebKitPage
        let error: URLError
        var allowed = false
        var delivered = false

        init(engine: WebKitPage, error: URLError) {
            self.engine = engine
            self.error = error
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let result = await engine.webView(view, decidePolicyFor: action)
            allowed = result == .allow && action.request.httpMethod == "GET"
            return result
        }

        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            engine.webView(view, didStartProvisionalNavigation: navigation)
            engine.webView(view, didFailProvisionalNavigation: navigation, withError: error)
            delivered = true
            view.stopLoading()
        }
    }

    /// Answers a load the way WebKit does after the policy refused an empty page.
    @MainActor private final class EmptyAnswer: NSObject, WKNavigationDelegate {
        let engine: WebKitPage
        let response: HTTPURLResponse
        let error: NSError
        var main = true
        var policy: WKNavigationResponsePolicy?

        init(engine: WebKitPage, response: HTTPURLResponse, error: NSError) {
            self.engine = engine
            self.response = response
            self.error = error
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            await engine.webView(view, decidePolicyFor: action)
        }

        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            engine.webView(view, didStartProvisionalNavigation: navigation)
            policy = engine.responsePolicy(response, main: main, displayable: true)
            engine.webView(view, didFailProvisionalNavigation: navigation, withError: error)
            view.stopLoading()
        }
    }

    @MainActor @Test(arguments: [true, false])
    func `An empty 404 keeps the page before it and explains`(refused: Bool) async throws {
        let engine = WebKitPage()
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        let view = try #require(model.open() as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        let url = try #require(URL(string: "https://coast.example/a?q=tide"))
        let response = try #require(
            HTTPURLResponse(
                url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "0"]))
        // A lost connection after the answer stays a lost connection.
        let error =
            refused ? NSError(domain: "WebKitErrorDomain", code: 102) : URLError(.notConnectedToInternet) as NSError
        let delegate = EmptyAnswer(engine: engine, response: response, error: error)
        view.navigationDelegate = delegate
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Offline</p>")
        let limit = ContinuousClock.now + .seconds(10)
        while delegate.policy == nil && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        #expect(delegate.policy == .cancel)
        #expect(model.phase == .ready)
        #expect(model.navigation.failure == (refused ? .notFound : .offline))
        #expect(model.navigation.missingSite?.url.absoluteString == (refused ? "https://coast.example/" : nil))
        model.returnToPage()
        #expect(model.navigation.failure == nil && model.navigation.missingSite == nil)
    }

    @MainActor @Test func `An empty 404 in a frame, a preview or a sign-in stays with the website`() async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        let view = try #require(engine.open { _ in } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while !view.isLoading && .now < deadline { await Task.yield() }
        try #require(view.isLoading)
        let url = try #require(URL(string: "https://coast.example/a"))
        let response = try #require(
            HTTPURLResponse(
                url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "0"]))
        try #require(engine.responsePolicy(response, main: true, displayable: true) == .cancel)
        #expect(engine.responsePolicy(response, main: false, displayable: true) == .allow)
        engine.status.previewOnly = true
        #expect(engine.responsePolicy(response, main: true, displayable: true) == .allow)
        engine.status.previewOnly = false
        engine.status.finishAuthentication = { _ in false }
        #expect(engine.responsePolicy(response, main: true, displayable: true) == .allow)
    }

    @MainActor @Test(arguments: [URLError.Code.serverCertificateUntrusted, .notConnectedToInternet])
    func `Only the offline error offers to repeat an eligible request`(code: URLError.Code) async throws {
        let engine = WebKitPage()
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        let view = try #require(model.open() as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        let url = try #require(URL(string: "https://example.com/"))
        let delegate = FailedLoad(engine: engine, error: URLError(code))
        view.navigationDelegate = delegate
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Offline</p>")
        let failureDeadline = ContinuousClock.now + .seconds(10)
        while !delegate.delivered && .now < failureDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(delegate.delivered && delegate.allowed)
        let offline = code == .notConnectedToInternet
        #expect(model.navigation.failure == (offline ? .offline : .certificate))
        #expect(model.navigation.retryAddress?.url == (offline ? url : nil))
    }

    /// Fails the load that a submitted address starts, before a server could answer.
    @MainActor private final class RefusedVisit: NSObject, WKNavigationDelegate {
        let engine: WebKitPage
        let code: URLError.Code
        var failures = 0

        init(engine: WebKitPage, code: URLError.Code) {
            self.engine = engine
            self.code = code
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            await engine.webView(view, decidePolicyFor: action)
        }

        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            engine.webView(view, didStartProvisionalNavigation: navigation)
            view.stopLoading()
            engine.webView(view, didFailProvisionalNavigation: navigation, withError: URLError(code))
            failures += 1
        }
    }

    @MainActor
    @Test(arguments: [
        ("http://coast.example/a", URLError.Code.cannotConnectToHost, true),
        ("http://coast.example/a", .timedOut, true),
        ("http://coast.example/a", .cannotFindHost, false),
        ("http://coast.example/a", .serverCertificateUntrusted, false),
        ("https://coast.example/a", .cannotConnectToHost, false),
        ("coast.example/a", .timedOut, false),
    ])
    func `Only a public site asked for over HTTP explains why Plume needs HTTPS`(
        input: String, code: URLError.Code, explained: Bool
    ) async throws {
        let engine = WebKitPage()
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        let view = try #require(model.open() as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        let delegate = RefusedVisit(engine: engine, code: code)
        view.navigationDelegate = delegate
        engine.perform(.visit(try #require(AddressInput.destination(input))))
        // A second try must not lose the explanation.
        for attempt in 1...2 {
            let limit = ContinuousClock.now + .seconds(10)
            while delegate.failures < attempt && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
            try #require(delegate.failures == attempt)
            let page = model.navigation
            #expect(page.missingHTTPS == explained)
            #expect(page.httpOffer == nil && page.routerReview == nil && page.currentHTTPVisit == nil)
            guard page.failure != .certificate else { return }
            #expect(page.failure == .unreachable && page.retryAddress?.url.scheme == "https")
            if attempt == 1 { model.retryFailure() }
        }
    }
}
