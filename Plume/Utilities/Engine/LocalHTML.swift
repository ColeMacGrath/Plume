// plume-allow: holds the web view of a local document, which is a UIView on iPhone and iPad.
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

    /// Verifies a regular file and limits an optional user grant to a selected ancestor.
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
        let root = folder.resolvingSymlinksInPath().pathComponents
        let child = url.resolvingSymlinksInPath().pathComponents
        guard root.count > 1, child.count > root.count, child.starts(with: root),
            child == url.standardizedFileURL.pathComponents, root == folder.standardizedFileURL.pathComponents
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
    private(set) var content: PlatformView?
    /// The current rights, independent of a remembered decision.
    private(set) var rights = HTMLRights()
    /// Active saved decision, cleared on revocation.
    private(set) var grantID: UUID?
    /// The space's optional persistence service.
    ///
    /// iPhone and iPad allow a file once only. They have no list where a remembered choice could be taken back.
    var permissions: HTMLPermissions? {
        #if os(macOS)
            proxy?.htmlPermissions
        #else
            nil
        #endif
    }
    /// The file name shown in the native approval.
    var name: String { file.url.lastPathComponent }
    /// The identity of this review, so a late answer cannot apply to a later one in the same tab.
    private(set) var reviewID: UUID?
    /// Whether the document's permission card or sheet is open.
    var reviewing: Bool {
        get { reviewID != nil }
        set { if newValue != self.reviewing { reviewID = newValue ? UUID() : nil } }
    }
    private var checkedGrants = false
    private var token: UUID?
    /// A containing folder explicitly chosen for this document.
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
        guard content == nil, loading == nil, !failed, !closed else { return }
        if token == nil {
            token = proxy?.controller.addObserver { [weak self] in
                if self?.rights.network == true { self?.restrict() }
            }
        }
        guard !checkedGrants, let permissions else { reload(); return }
        checkedGrants = true
        permissions.observe(self)
        loading = Task { [weak self] in
            await permissions.load()
            guard let self, !closed, !Task.isCancelled else { return }
            loading = nil
            let path = file.url.standardizedFileURL.path(percentEncoded: false)
            let candidates = permissions.usable.filter {
                $0.project ? path.hasPrefix($0.path + "/") : path == $0.path
            }
            if let grant = candidates.max(by: { $0.path.count < $1.path.count }) {
                do {
                    let scope = try grant.match(file)
                    rights = grant.rights
                    grantID = grant.id
                    load(folder: scope)
                    return
                } catch { rights = HTMLRights() }
            }
            reload()
        }
    }

    /// Ends any review and prevents link activation after a space or tab switch.
    func hide() {
        visible = false
        reviewing = false
    }

    /// Revokes all live rights and replaces the page with a restricted local load.
    func restrict() {
        rights = HTMLRights()
        grantID = nil
        load(folder: nil)
    }

    /// Applies only the choices just approved in the active document’s review.
    ///
    /// - Parameters:
    ///   - choice: The independent rights.
    ///   - remember: Whether to persist them for this space.
    ///   - project: Whether future HTML documents in the chosen folder inherit them.
    func approve(_ choice: HTMLRights, remember: Bool, project: Bool) async {
        guard !closed, visible, let review = reviewID else { return }
        let selected = folder
        let revision = proxy?.revision
        let scope = await file.scope(folder: selected)
        guard !closed, visible, reviewID == review else { return }
        guard scope != nil, folder == selected, revision == proxy?.revision,
            !(choice.assets || project) || selected != nil
        else { wrongFolder = true; return }
        if remember, let permissions {
            guard let grant = try? HTMLGrant(file: file, folder: selected, project: project, rights: choice)
            else { wrongFolder = true; return }
            await permissions.change(grant)
            guard !closed, visible, reviewID == review, revision == proxy?.revision,
                permissions.usable.contains(where: { $0.id == grant.id })
            else { return }
            grantID = grant.id
        } else {
            grantID = nil
        }
        rights = choice
        reviewing = false
        load(folder: selected)
    }

    #if os(iOS)
        /// Whether nothing under a finger can scroll up any more.
        ///
        /// - Parameter point: The finger, in the window.
        /// - Returns: True while no document is mounted.
        func isAtTop(under point: CGPoint) -> Bool {
            (content as? WKWebView)?.isScrolledToTop(under: point) != false
        }
    #endif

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
        if choice == nil { rights.assets = false }
        accessingFolder = choice?.startAccessingSecurityScopedResource() == true
        loading = Task { [weak self, file] in
            let scope = await file.scope(folder: choice)
            guard let self, !Task.isCancelled, !closed else { return }
            defer { if !Task.isCancelled { loading = nil } }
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
            if rights.network {
                guard let proxy, !proxy.lockedOut else { failed = true; return }
                proxy.apply(to: store)
                guard let trackers = await StarterRules.shared.rules() else {
                    if !Task.isCancelled { failed = true }
                    return
                }
                guard !Task.isCancelled, !closed else { return }
                configuration.userContentController.add(trackers)
            } else {
                store.proxyConfigurations = [.nowhere]
                // WebKit's content rule grammar does not support regular expression alternation.
                let rules = """
                    [
                      {"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}},
                      {"trigger":{"url-filter":"^wss?://"},"action":{"type":"block"}},
                      {"trigger":{"url-filter":"^ftp://"},"action":{"type":"block"}}
                    ]
                    """
                guard
                    let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                        forIdentifier: "plume.local.offline", encodedContentRuleList: rules)
                else { if !Task.isCancelled { failed = true }; return }
                guard !Task.isCancelled, !closed else { return }
                configuration.userContentController.add(list)
            }
            configuration.defaultWebpagePreferences.allowsContentJavaScript = rights.scripts
            if rights.scripts, !Self.turnOffCalls(in: configuration) {
                failed = true
                return
            }
            configuration.websiteDataStore = store
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            let view = WKWebView(frame: .zero, configuration: configuration)
            if rights.network, let proxy {
                let revision = proxy.revision
                let installed = await proxy.syncSubresourceRules(on: view)
                guard installed, !Task.isCancelled, !closed, revision == proxy.revision else {
                    proxy.detach(view)
                    if !Task.isCancelled && !closed { failed = true }
                    return
                }
            }
            view.navigationDelegate = self
            view.uiDelegate = self
            content = view
            if view.loadFileURL(file.url, allowingReadAccessTo: rights.assets ? scope : file.url) == nil { fail(view) }
        }
    }

    /// Takes away the calls of a page whose scripts may run.
    ///
    /// They reach other computers without the space’s proxy and without the rules that keep a file offline.
    ///
    /// The App Store version has no public switch for calls alone. It uses Lockdown Mode for this document and its
    /// frames, which also leaves out WebTransport, WebAssembly, WebGL, service workers and the compiler that makes scripts
    /// fast. Should a later system bring calls back, the document stops before its first script.
    ///
    /// - Parameter configuration: The settings of a view that doesn’t exist yet.
    /// - Returns: False when calls stay on. The file must not open then.
    static func turnOffCalls(in configuration: WKWebViewConfiguration) -> Bool {
        #if PLUME_STORE
            configuration.defaultWebpagePreferences.isLockdownModeEnabled = true
            configuration.userContentController.addUserScript(
                WKUserScript(
                    source: "if (typeof RTCPeerConnection !== 'undefined') window.stop();",
                    injectionTime: .atDocumentStart, forMainFrameOnly: false))
            return configuration.defaultWebpagePreferences.isLockdownModeEnabled
        #else
            return PrivateWebKit.live.disablePeerConnections(on: configuration.preferences).isApplied
        #endif
    }

    /// Stops the document and balances security-scoped access when the tab or window closes.
    func close() {
        closed = true
        if let token { proxy?.controller.removeObserver(token) }
        token = nil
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
            if frame.isMainFrame {
                if url.isFileURL, url.standardizedFileURL == file.url.standardizedFileURL { return .allow }
            } else if url.absoluteString == "about:blank"
                || (rights.network && url.scheme == "https" && WebAddress(url) != nil)
            {
                // The document inside itself would repeat without end.
                return .allow
            }
        }
        if visible, rights.network, !rights.scripts, action.navigationType == .linkActivated,
            action.sourceFrame.isMainFrame,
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

    #if os(macOS)
        func webView(
            _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
        ) { completionHandler(nil) }
    #endif
}

#if os(macOS)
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
#else
    /// Attaches the tab’s existing isolated document to the active viewport.
    struct LocalHTMLView: UIViewRepresentable {
        /// The validated document owned by the tab.
        let content: UIView

        /// A permission decision owns the keyboard, touch and reading order until the card has closed.
        let shielded: Bool

        func makeUIView(context: Context) -> UIView { UIView() }

        func updateUIView(_ host: UIView, context: Context) {
            // WebKit exposes its own accessibility tree across processes. Remove it for the whole decision.
            // The system’s temporary stand-in never goes to disk and cannot receive a tap or change its text.
            host.isUserInteractionEnabled = !shielded
            host.accessibilityElementsHidden = shielded
            if shielded {
                guard content.superview === host else { return }
                content.endEditing(true)
                let still = content.snapshotView(afterScreenUpdates: false)
                content.removeFromSuperview()
                if let still { show(still, in: host) }
            } else if content.superview !== host {
                host.subviews.first?.removeFromSuperview()
                show(content, in: host)
            }
        }

        private func show(_ child: UIView, in host: UIView) {
            child.frame = host.bounds
            child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(child)
        }

        static func dismantleUIView(_ view: UIView, coordinator: ()) {
            (view.subviews.first as? WKWebView)?.pauseAllMediaPlayback()
        }
    }
#endif
