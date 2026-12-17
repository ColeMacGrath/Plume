import AppKit
import WebKit

/// The lifetime of one page and the native view a window borrows to display it.
protocol PageEngine: AnyObject {
    /// Opens the saved document on first use and returns its view until the page closes.
    ///
    /// - Parameter report: Receives the outcome of loading the document or losing its content process.
    /// - Returns: The same view on repeated calls until close.
    func open(report: @escaping (Bool) -> Void) -> NSView

    /// Stops the current load and releases the page, if open.
    func close()
}

/// A single offline page with a separate, temporary store.
final class WebKitPage: NSObject, PageEngine, WKNavigationDelegate {
    private var page: WKWebView?
    private var report: ((Bool) -> Void)?
    private var awaitingInitialRequest = false

    private var startFailure: Task<Void, Never>?
    private let start: (WKWebView, String) -> WKNavigation?

    /// Creates an unopened page with a replaceable document loader for failure tests.
    ///
    /// - Parameter start: Starts the document load or returns nil when WebKit refuses it.
    init(start: @escaping (WKWebView, String) -> WKNavigation? = { $0.loadHTMLString($1, baseURL: nil) }) {
        self.start = start
        super.init()
    }

    private static let document = """
        <!doctype html>
        <html lang="en"><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <meta name="color-scheme" content="light dark">
        <title>Flight feathers</title>
        <style>
          body { margin: 0; background: light-dark(#f7f6f2,#202122); color: light-dark(#252724,#efeee8);
                 font: 18px/1.55 system-ui; display: grid; min-height: 100vh; place-items: center }
          article { max-width: 30em; padding: 2em }
          small { font: 600 12px system-ui; letter-spacing: .17em; color: light-dark(#526856,#abc8ac) }
          h1 { font: 500 clamp(40px,6vw,68px)/1.1 Georgia,serif; margin: .28em 0 }
          p { margin: .8em 0 0 }
        </style>
        <article><small>FIELD NOTES  /  01</small>
        <h1>Flight feathers</h1>
        <p>Run a finger against the grain of a feather and its smooth surface splits into strands.
        Stroke it the other way and tiny hooks catch again, stitching the strands back together.</p></article></html>
        """

    func open(report: @escaping (Bool) -> Void) -> NSView {
        if let page { return page }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.upgradeKnownHostsToHTTPS = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.applicationNameForUserAgent =
            "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.underPageBackgroundColor = .windowBackgroundColor
        view.navigationDelegate = self
        self.report = report
        page = view
        awaitingInitialRequest = true
        if start(view, Self.document) == nil {
            awaitingInitialRequest = false
            // Leave SwiftUI's makeNSView update before publishing the failure.
            startFailure = Task { [weak self, weak view] in
                guard let view, !Task.isCancelled else { return }
                self?.fail(view)
            }
        }
        return view
    }

    func close() {
        startFailure?.cancel()
        startFailure = nil
        report = nil
        awaitingInitialRequest = false
        page?.stopLoading()
        page = nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === page, awaitingInitialRequest, action.targetFrame?.isMainFrame == true,
            action.request.url?.absoluteString == "about:blank"
        else { return .cancel }
        awaitingInitialRequest = false
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === page { report?(true) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        fail(webView)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        fail(webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail(webView)
    }

    private func fail(_ view: WKWebView) {
        guard view === page else { return }
        awaitingInitialRequest = false
        let notify = report
        report = nil
        notify?(false)
    }
}
