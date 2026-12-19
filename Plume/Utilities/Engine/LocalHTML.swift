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

/// Hosts a local document without browser cookies, permissions, extensions or history.
struct LocalHTMLView: NSViewRepresentable {
    /// The file to display.
    let file: LocalHTML
    /// The validated read scope.
    let scope: URL
    /// Reports a failed document load.
    let failed: () -> Void
    /// Hands a directly activated HTTPS link back to the browser.
    let open: (URL) -> Void

    /// Creates a delegate limited to this document.
    ///
    /// - Returns: A new navigation owner.
    func makeCoordinator() -> Delegate { Delegate(owner: self) }

    /// Loads a single file using a nonpersistent website data store.
    ///
    /// - Parameter context: The current SwiftUI host.
    /// - Returns: A fresh isolated document view.
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        if view.loadFileURL(file.url, allowingReadAccessTo: scope) == nil {
            Task { @MainActor in failed() }
        }
        return view
    }

    /// Keeps the original document mounted through unrelated SwiftUI updates.
    ///
    /// - Parameters:
    ///   - view: The current document.
    ///   - context: Its SwiftUI host.
    func updateNSView(_ view: WKWebView, context: Context) {}

    /// Ends playback and detaches the file before returning to the browser.
    ///
    /// - Parameters:
    ///   - view: The departing view.
    ///   - coordinator: Its navigation owner.
    static func dismantleNSView(_ view: WKWebView, coordinator: Delegate) {
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
        view.pauseAllMediaPlayback()
    }

    /// Keeps external navigation and device access outside the local page.
    final class Delegate: NSObject, WKNavigationDelegate, WKUIDelegate {
        private let owner: LocalHTMLView

        /// Binds document callbacks to their original host.
        ///
        /// - Parameter owner: The local viewer.
        init(owner: LocalHTMLView) { self.owner = owner }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy
        {
            guard let url = action.request.url, !action.shouldPerformDownload else { return .cancel }
            if let frame = action.targetFrame {
                if url.isFileURL, url.standardizedFileURL == owner.file.url.standardizedFileURL { return .allow }
                if !frame.isMainFrame && (url.scheme == "https" || url.absoluteString == "about:blank") {
                    return .allow
                }
            }
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
                url.scheme == "https", WebAddress(url) != nil
            {
                owner.open(url)
            }
            return .cancel
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: any Error) {
            if (error as? URLError)?.code != .cancelled { owner.failed() }
        }

        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: any Error
        ) {
            if (error as? URLError)?.code != .cancelled { owner.failed() }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { owner.failed() }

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
}
