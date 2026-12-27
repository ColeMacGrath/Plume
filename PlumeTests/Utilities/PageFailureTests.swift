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

    @Test func `Only a known change requests a relaunch`() throws {
        let info = try PropertyListEncoder().encode(["CFBundleVersion": "2"])
        #expect(EngineVersion.changed(from: "1", info: info))
        #expect(!EngineVersion.changed(from: "2", info: info))
        #expect(!EngineVersion.changed(from: "", info: info))
        #expect(!EngineVersion.changed(from: "1", info: Data()))
    }

    @MainActor @Test func `Repeated terminations leave the other tab alone and never restart the first`() throws {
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
}
