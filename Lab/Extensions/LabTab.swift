import WebKit

/// The one tab of the experiment, the way an extension sees it.
final class LabTab: NSObject, WKWebExtensionTab {
    /// The page in this tab.
    let webView: WKWebView
    /// The window that holds this tab.
    weak var window: LabWindow?

    /// Creates a tab for a web view.
    init(webView: WKWebView) {
        self.webView = webView
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
}

/// The one window of the experiment, the way an extension sees it.
final class LabWindow: NSObject, WKWebExtensionWindow {
    /// The only tab in this window.
    let tab: LabTab

    /// Creates a window around a tab.
    init(tab: LabTab) {
        self.tab = tab
        super.init()
        tab.window = self
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { [tab] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tab }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
}
