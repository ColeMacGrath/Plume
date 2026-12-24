import Observation
import WebKit

/// Hosts the installed provider’s own settings in an isolated tab.
@Observable final class ExtensionOptions: NSObject, WKNavigationDelegate, WKWebExtensionTab {
    private let context: WKWebExtensionContext
    private let controller: WKWebExtensionController
    /// Removes the row in its owner when the provider unloads.
    @ObservationIgnored var onRetire: (() -> Void)?
    private let view: WKWebView
    @ObservationIgnored private weak var ownerWindow: (any WKWebExtensionWindow)?
    private let initialURL: URL
    @ObservationIgnored private var activeNavigation: WKNavigation?
    /// Whether the first options document is opening.
    private(set) var loading = true
    /// Whether the provider became unavailable or its document could not load.
    private(set) var unavailable = false

    /// Creates a dedicated view only for the enabled provider’s declared options page.
    ///
    /// Returns nil if the provider’s other pages use a different website data store, which WebKit can’t mix.
    ///
    /// - Parameters:
    ///   - context: The verified provider in the current ordinary space.
    ///   - controller: The controller that owns that space.
    ///   - requested: A request for the declared options page or an anchor within it.
    init?(context: WKWebExtensionContext, controller: WKWebExtensionController, requested: URL? = nil) {
        guard let url = Self.verifiedURL(requested, context: context, controller: controller),
            let configuration = context.webViewConfiguration,
            configuration.websiteDataStore === controller.configuration.defaultWebsiteDataStore
        else { return nil }
        self.context = context
        self.controller = controller
        initialURL = url
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        view.navigationDelegate = self
        activeNavigation = view.load(URLRequest(url: url))
        if activeNavigation == nil { close() }
    }

    /// Validates a declared settings page, allowing only a bounded fragment to differ from its URL.
    ///
    /// - Parameters:
    ///   - requested: A destination supplied by the extension, or nil for its default options page.
    ///   - context: The active extension that owns the page.
    ///   - controller: Its ordinary space’s controller.
    /// - Returns: The verified address, or nil for an unrelated or unavailable page.
    static func verifiedURL(_ requested: URL?, context: WKWebExtensionContext, controller: WKWebExtensionController)
        -> URL?
    {
        guard context.isLoaded, context.errors.isEmpty, !context.hasAccessToPrivateData,
            context.webExtensionController === controller, let declared = context.optionsPageURL,
            controller.extensionContext(for: declared) === context
        else { return nil }
        let address = requested ?? declared
        guard address.user == nil, address.password == nil, address.port == nil,
            controller.extensionContext(for: address) === context,
            var target = URLComponents(url: address, resolvingAgainstBaseURL: false),
            var base = URLComponents(url: declared, resolvingAgainstBaseURL: false)
        else { return nil }
        if let fragment = target.percentEncodedFragment {
            guard fragment.utf8.count <= 256, fragment.utf8.allSatisfy({ (33...126).contains($0) }),
                let decoded = target.fragment,
                decoded.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else { return nil }
        }
        target.fragment = nil
        base.fragment = nil
        guard let targetURL = target.url, let baseURL = base.url, targetURL.absoluteString == baseURL.absoluteString
        else {
            return nil
        }
        return address
    }

    /// Checks whether this still-open document belongs to the current verified context.
    ///
    /// - Parameters:
    ///   - context: The extension requesting its own options.
    ///   - controller: The controller for that space.
    /// - Returns: Whether the same live context owns this document.
    func belongs(to context: WKWebExtensionContext, in controller: WKWebExtensionController) -> Bool {
        self.context === context && self.controller === controller && accepts(context.optionsPageURL)
    }

    /// Follows an explicit request for the declared options page, preserving an existing view.
    ///
    /// - Parameter requested: An optional address for the settings page.
    /// - Returns: Whether the request still belongs to the live provider.
    func show(_ requested: URL?) -> Bool {
        guard !unavailable, let url = Self.verifiedURL(requested, context: context, controller: controller) else {
            return false
        }
        guard requested != nil, (view.url ?? initialURL) != url else { return true }
        guard let navigation = view.load(URLRequest(url: url)) else { return false }
        activeNavigation = navigation
        return true
    }

    /// Associates an options tab returned to its extension with the originating ordinary window.
    ///
    /// - Parameter window: The same window from which it was opened.
    func bind(to window: any WKWebExtensionWindow) { ownerWindow = window }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        belongs(to: context, in: controller) ? ownerWindow : nil
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? {
        belongs(to: context, in: controller) ? view : nil
    }

    func url(for context: WKWebExtensionContext) -> URL? {
        belongs(to: context, in: controller) ? view.url ?? initialURL : nil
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

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeNavigation === navigation else { return }
        guard accepts(webView.url) else { close(); return }
        activeNavigation = nil
        loading = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if activeNavigation === navigation { close() }
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        if activeNavigation === navigation { close() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        close()
    }
}
