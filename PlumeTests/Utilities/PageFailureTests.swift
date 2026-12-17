import Foundation
import Testing
import WebKit

@testable import Plume

/// Checks recovery without connecting to a server or trusting a test certificate.
struct PageFailureTests {
    @Test(arguments: [
        URLError.Code.serverCertificateHasBadDate, .serverCertificateNotYetValid,
        .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed,
        .clientCertificateRejected, .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
    ])
    func `Trust failures always lead to the certificate page`(code: URLError.Code) {
        #expect(PageFailure.reason(URLError(code)) == .certificate)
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
        while !delegate.delivered && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(delegate.delivered && delegate.allowed)
        let offline = code == .notConnectedToInternet
        #expect(model.navigation.failure == (offline ? .offline : .certificate))
        #expect(model.navigation.retryAddress?.url == (offline ? url : nil))
    }
}
