import AppKit
import WebKit

/// The lifetime of one page and the native view a window borrows to display it.
protocol PageEngine: AnyObject {
    /// The history, loading and committed security state for this page.
    var status: PageNavigation { get }

    /// Sends a command to the open page.
    ///
    /// - Parameter command: A user request from the browser controls.
    func perform(_ command: PageCommand)

    /// Opens the saved document on first use and returns its view until the page closes.
    ///
    /// - Parameter report: Receives the outcome of loading the document or losing its content process.
    /// - Returns: The same view on repeated calls until close.
    func open(report: @escaping (Bool) -> Void) -> NSView

    /// Stops the current load and releases the page, if open.
    func close()
}

/// A browser page with a separate, temporary store.
final class WebKitPage: NSObject, PageEngine, WKNavigationDelegate {
    let status = PageNavigation()
    private var observations: [NSKeyValueObservation] = []
    private var active: WKNavigation?
    private var permitsLocalResponse = false
    private var provisional = false
    private var hasDisplayedPage = false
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
        configuration.defaultWebpagePreferences.preferredHTTPSNavigationPolicy = .errorOnFailure
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.applicationNameForUserAgent =
            "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.underPageBackgroundColor = .windowBackgroundColor
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = self
        self.report = report
        page = view
        awaitingInitialRequest = true
        observe(view)
        active = start(view, Self.document)
        if active == nil {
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
        observations.removeAll()
        hasDisplayedPage = false
        active = nil
        permitsLocalResponse = false
        provisional = false
        status.reset()
        page?.stopLoading()
        page = nil
    }

    func perform(_ command: PageCommand) {
        guard hasDisplayedPage, let page, report != nil else { return }
        let request: WKNavigation?
        switch command {
        case .visit(let address):
            guard NavigationPolicy.allows(address.url, mainFrame: true, allowsLocal: false) else {
                status.failed = true
                return
            }
            request = page.load(URLRequest(url: address.url))
        case .back:
            request = page.goBack()
        case .forward:
            request = page.goForward()
        case .reload:
            request = page.reload()
        case .stop:
            page.stopLoading()
            status.progress = nil
            return
        }
        // A history move within one document can return a navigation without starting a load.
        // Only didStartProvisionalNavigation opens the progress and commit tracking interval.
        status.failed = request == nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === page, report != nil else { return .cancel }
        let main = action.targetFrame?.isMainFrame
        let local =
            awaitingInitialRequest || action.navigationType == .backForward
            || (action.navigationType == .reload && status.location == .local)
        guard NavigationPolicy.allows(action.request.url, mainFrame: main, allowsLocal: local) else {
            if main == true { status.failed = true }
            return .cancel
        }
        if main == true {
            awaitingInitialRequest = false
            permitsLocalResponse = local && action.request.url?.absoluteString == "about:blank"
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        guard webView === page, report != nil, response.canShowMIMEType,
            NavigationPolicy.allows(
                response.response.url, mainFrame: response.isForMainFrame, allowsLocal: permitsLocalResponse)
        else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === page, report != nil else { return }
        active = navigation
        provisional = true
        status.failed = false
        status.progress = webView.estimatedProgress
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === page, navigation === active, report != nil else { return }
        provisional = false
        status.location = .committed(webView.url, trusted: false, encrypted: false)
        guard status.location != .empty, status.location != .local || permitsLocalResponse else {
            fail(webView)
            return
        }
        refresh(webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === page, navigation === active, report != nil else { return }
        active = nil
        status.progress = nil
        refresh(webView)
        hasDisplayedPage = true
        report?(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        guard webView === page, navigation === active else { return }
        status.progress = nil
        if (error as? URLError)?.code != .cancelled { status.failed = true }
        active = nil
        if !hasDisplayedPage { fail(webView) }
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        guard webView === page, navigation === active else { return }
        active = nil
        provisional = false
        status.progress = nil
        if (error as? URLError)?.code != .cancelled { status.failed = true }
        if !hasDisplayedPage { fail(webView) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail(webView)
    }

    private func observe(_ view: WKWebView) {
        // These KVO properties belong to the main-actor web view. Always read current values together.
        func watch<Value>(_ path: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            view.observe(path) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.refresh(view) }
            }
        }
        observations = [
            view.observe(\.estimatedProgress) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self, view === self.page, self.status.isLoading else { return }
                    self.status.progress = view.estimatedProgress
                }
            },
            watch(\.serverTrust), watch(\.hasOnlySecureContent),
            watch(\.url), watch(\.canGoBack), watch(\.canGoForward),
        ]
    }

    private func refresh(_ view: WKWebView) {
        guard view === page, report != nil else { return }
        status.canGoBack = view.canGoBack
        status.canGoForward = view.canGoForward
        guard !provisional, case .web(let current, _) = status.location,
            let url = view.url,
            let address = url == current.url ? current : WebAddress(url),
            address.authority == current.authority,
            url.scheme == current.url.scheme
        else { return }
        status.location = .committed(address, trusted: view.serverTrust != nil, encrypted: view.hasOnlySecureContent)
    }

    private func fail(_ view: WKWebView) {
        guard view === page else { return }
        awaitingInitialRequest = false
        active = nil
        status.reset()
        let notify = report
        report = nil
        notify?(false)
    }
}
