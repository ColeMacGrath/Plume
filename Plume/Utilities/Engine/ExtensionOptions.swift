import Observation
import WebKit

/// Hosts the installed provider’s own settings in an isolated tab.
@Observable final class ExtensionOptions: NSObject, WKNavigationDelegate {
    private let context: WKWebExtensionContext
    private let controller: WKWebExtensionController
    /// Removes the row in its owner when the provider unloads.
    @ObservationIgnored var onRetire: (() -> Void)?
    private let view: WKWebView
    /// Whether the first options document is opening.
    private(set) var loading = true
    /// Whether the provider became unavailable or its document could not load.
    private(set) var unavailable = false

    /// Creates a dedicated view only for the enabled provider’s declared options page.
    ///
    /// - Parameters:
    ///   - context: The verified provider in the current ordinary space.
    ///   - controller: The controller that owns that space.
    init?(context: WKWebExtensionContext, controller: WKWebExtensionController) {
        guard context.isLoaded, context.errors.isEmpty, !context.hasAccessToPrivateData,
            context.webExtensionController === controller, let url = context.optionsPageURL,
            controller.extensionContext(for: url) === context, let configuration = context.webViewConfiguration
        else { return nil }
        self.context = context
        self.controller = controller
        configuration.websiteDataStore = controller.configuration.defaultWebsiteDataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        if view.load(URLRequest(url: url)) == nil { close() }
    }

    /// The provider’s document inside the settings tab.
    var content: NSView { view }

    /// Checks each navigation against the current controller, including after an origin rotation.
    ///
    /// - Parameter url: The requested frame or response URL.
    /// - Returns: True only for resources belonging to this same live extension.
    func accepts(_ url: URL?) -> Bool {
        guard !unavailable, context.isLoaded, context.errors.isEmpty, !context.hasAccessToPrivateData,
            let url, url.user == nil, url.password == nil, url.port == nil
        else { return false }
        return controller.extensionContext(for: url) === context
    }

    /// Releases the document before unloading its provider, then closes the owning tab.
    func retire() {
        let remove = onRetire
        onRetire = nil
        close()
        remove?()
    }

    /// Stops loading and immediately hides an invalidated document.
    func close() {
        unavailable = true
        loading = false
        view.isHidden = true
        view.stopLoading()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === view, action.targetFrame != nil, !action.shouldPerformDownload, accepts(action.request.url)
        else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
        -> WKNavigationResponsePolicy
    {
        guard webView === view, response.canShowMIMEType, accepts(response.response.url) else { return .cancel }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard accepts(webView.url) else { close(); return }
        loading = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        close()
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        close()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        close()
    }
}
