import Foundation
import SwiftUI
import WebKit

/// An HTML file opened by macOS, scoped to one isolated viewer.
struct LocalHTML: Identifiable {
    /// The identity of this opening, independent of the file name.
    let id = UUID()
    /// The local file delivered by the system.
    let url: URL

    /// Accepts a local HTML file URL without a remote authority or an ambiguous suffix.
    ///
    /// - Parameter url: The open event supplied by macOS.
    init?(_ url: URL) {
        guard url.isFileURL, url.baseURL == nil, url.host()?.isEmpty != false,
            url.query() == nil, url.fragment() == nil, url.user() == nil, url.password() == nil, url.port == nil,
            !url.absoluteString.lowercased().contains("%00"),
            ["html", "htm"].contains(url.pathExtension.lowercased())
        else { return nil }
        self.url = url
    }

    /// Verifies a regular file and limits an optional user grant to its direct parent.
    ///
    /// - Parameter folder: The folder explicitly selected in this viewer.
    /// - Returns: The maximum read scope for WebKit, or nil if validation fails.
    @concurrent func scope(folder: URL?) async -> URL? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
            values.isSymbolicLink == false, values.isRegularFile == true, let size = values.fileSize,
            (1...32 * 1024 * 1024).contains(size)
        else { return nil }
        guard let folder else { return url }
        guard folder.isFileURL, folder.host()?.isEmpty != false,
            let info = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
            info.isDirectory == true, info.isSymbolicLink == false
        else { return nil }
        let parent = url.resolvingSymlinksInPath().deletingLastPathComponent()
        guard parent.pathComponents.count > 1, parent.pathComponents == folder.resolvingSymlinksInPath().pathComponents
        else { return nil }
        return folder
    }
}

/// Retains one isolated local document and its read grants for the life of a tab.
@Observable final class LocalHTMLPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let file: LocalHTML
    private let open: (URL) -> Void
    private let proxy: WebKitProxyBridge?
    private var accessingFile = false
    private var accessingFolder = false
    private var closed = false
    private var visible = false
    private var loading: Task<Void, Never>?
    /// The mounted document, kept alive while another tab is selected.
    private(set) var content: NSView?
    /// The direct parent explicitly chosen for this document.
    private(set) var folder: URL?
    /// Whether the folder picker should be presented.
    var choosing = false
    /// Whether the last folder selection failed validation.
    private(set) var wrongFolder = false
    /// Whether the file could not be opened.
    private(set) var failed = false

    /// Defers read access until the tab appears.
    ///
    /// - Parameters:
    ///   - file: The document provided by macOS.
    ///   - proxy: Optional proxy bridge ensuring embedded HTTPS assets obey global/space kill-switch rules.
    ///   - open: Routes a user-activated HTTPS link from this tab.
    init(file: LocalHTML, proxy: WebKitProxyBridge? = nil, open: @escaping (URL) -> Void) {
        self.file = file
        self.proxy = proxy
        self.open = open
    }

    /// Opens the document on first display without resetting a returning tab.
    func display() {
        visible = true
        if content == nil && loading == nil && !failed { reload() }
    }

    /// Prevents link activation after a space or tab switch.
    func hide() { visible = false }

    /// Rechecks the active grant before reloading from disk.
    func reload() { load(folder: folder) }

    /// Replaces any previous grant, including when disconnecting a folder.
    ///
    /// - Parameter choice: A user-selected parent directory or nil for file-only access.
    func load(folder choice: URL?) {
        guard !closed else { return }
        loading?.cancel()
        releaseView()
        if !accessingFile { accessingFile = file.url.startAccessingSecurityScopedResource() }
        failed = false
        wrongFolder = false
        folder = choice
        accessingFolder = choice?.startAccessingSecurityScopedResource() == true
        loading = Task { [weak self, file] in
            let scope = await file.scope(folder: choice)
            guard let self, !Task.isCancelled, !closed else { return }
            loading = nil
            guard let scope else {
                if choice != nil {
                    load(folder: nil)
                    wrongFolder = true
                } else {
                    failed = true
                }
                return
            }
            let configuration = WKWebViewConfiguration()
            let store = WKWebsiteDataStore.nonPersistent()
            proxy?.apply(to: store)
            configuration.websiteDataStore = store
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            let view = WKWebView(frame: .zero, configuration: configuration)
            if let proxy {
                let installed = await proxy.syncSubresourceRules(on: view)
                guard installed, !Task.isCancelled, !closed else {
                    failed = true
                    return
                }
            }
            view.navigationDelegate = self
            view.uiDelegate = self
            content = view
            if view.loadFileURL(file.url, allowingReadAccessTo: scope) == nil { fail(view) }
        }
    }

    /// Stops the document and balances security-scoped access when the tab or window closes.
    func close() {
        closed = true
        loading?.cancel()
        loading = nil
        releaseView()
        if accessingFile { file.url.stopAccessingSecurityScopedResource() }
        accessingFile = false
    }

    private func releaseView() {
        if let view = content as? WKWebView {
            proxy?.detach(view)
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.stopLoading()
            view.pauseAllMediaPlayback()
        }
        content = nil
        if accessingFolder { folder?.stopAccessingSecurityScopedResource() }
        accessingFolder = false
        folder = nil
    }

    private func fail(_ view: WKWebView) {
        guard content === view else { return }
        releaseView()
        failed = true
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === content,
            let url = action.request.url, !action.shouldPerformDownload
        else { return .cancel }
        if let frame = action.targetFrame {
            if url.isFileURL, url.standardizedFileURL == file.url.standardizedFileURL { return .allow }
            if !frame.isMainFrame && (url.scheme == "https" || url.absoluteString == "about:blank") {
                return .allow
            }
        }
        if visible, action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
            url.scheme == "https", WebAddress(url) != nil
        {
            open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
        if (error as? URLError)?.code != .cancelled { fail(webView) }
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error
    ) {
        if (error as? URLError)?.code != .cancelled { fail(webView) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(webView) }

    func webView(
        _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void
    ) { decisionHandler(.deny) }

    @available(macOS 27, *)
    func webView(
        _ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo
    ) async -> WKPermissionDecision { .deny }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) { completionHandler(nil) }
}

/// Attaches the tab’s existing isolated document to the active viewport.
struct LocalHTMLView: NSViewRepresentable {
    /// The validated document owned by the tab.
    let content: NSView

    func makeNSView(context: Context) -> NSView { content }
    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? WKWebView)?.pauseAllMediaPlayback()
    }
}
