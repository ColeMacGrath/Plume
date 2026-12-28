import AuthenticationServices
import SwiftUI

/// Mediates app sign-in on one dedicated page without accepting callbacks through external links.
final class BrowserAuthentication: NSObject, ASWebAuthenticationSessionWebBrowserSessionHandling, NSWindowDelegate {
    private weak var sessions: WindowSessions?
    private var pending: ASWebAuthenticationSessionRequest?
    private var page: BrowserModel?
    private var window: NSWindow?

    /// Registers this instance with the system after launch.
    ///
    /// - Parameters:
    ///   - sessions: The ordinary profile for requests that permit shared cookies.
    ///   - manager: The system’s source of requests, or nil to receive none from other apps.
    func register(
        _ sessions: WindowSessions, manager: ASWebAuthenticationSessionWebBrowserSessionManager? = .shared
    ) {
        self.sessions = sessions
        manager?.sessionHandler = self
    }

    /// Delivers a system request to the main thread in order with cancellation.
    ///
    /// - Parameter request: The originating app’s request.
    nonisolated func begin(_ request: ASWebAuthenticationSessionRequest!) {
        guard let request else { return }
        performSelector(onMainThread: #selector(start(_:)), with: request, waitUntilDone: false)
    }

    /// Closes only the window associated with the supplied system identity, and confirms it to the system.
    ///
    /// - Parameter request: The request withdrawn by its app.
    nonisolated func cancel(_ request: ASWebAuthenticationSessionRequest!) {
        guard let request else { return }
        performSelector(onMainThread: #selector(withdraw(_:)), with: request, waitUntilDone: false)
    }

    @objc private func start(_ request: ASWebAuthenticationSessionRequest) {
        guard let sessions, pending == nil, let address = WebAddress(request.url),
            request.url.scheme?.lowercased() == "https", request.url.baseURL == nil,
            let callback = request.callback, !callback.matchesURL(request.url),
            request.additionalHeaderFields?.isEmpty != false
        else {
            request.cancelWithError(ASWebAuthenticationSessionError(.canceledLogin))
            return
        }
        pending = request
        let ephemeral = request.shouldUseEphemeralSession
        let space: SpacesModel
        if ephemeral {
            let ephemeralStorage = WebKitStorage()
            ephemeralStorage.proxy = WebKitProxyBridge(controller: sessions.proxy, spaceID: nil)
            space = SpacesModel(storage: ephemeralStorage)
        } else {
            space = sessions.space
        }
        let restoration = PageRestoration(address: address, engine: .webKit)
        let browser = BrowserModel(engine: space.page(restoring: restoration), restoration: restoration)
        page = browser
        browser.navigation.scripts = ephemeral ? ScriptPolicy() : sessions.scripts
        // Xcode and other developer tools race this system callback against a local port of their own.
        browser.navigation.loopback = LoopbackReturn(request.url)
        let id = request.uuid
        browser.navigation.finishAuthentication = { [weak self] url in
            guard let self, let request = pending, request.uuid == id, callback.matchesURL(url) else { return false }
            guard Self.accepts(url, matching: callback) else {
                cancelCurrent()
                return true
            }
            pending = nil
            request.complete(withCallbackURL: url)
            dismiss()
            return true
        }
        let content = SignInWindow(browser: browser, host: address.authority, temporary: ephemeral) { [weak self] in
            guard self?.pending?.uuid == id else { return }
            self?.cancelCurrent()
        }
        let host = NSHostingController(rootView: content)
        let panel = NSWindow(contentViewController: host)
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.title = String(localized: "Sign in")
        panel.delegate = self
        window = panel
        panel.setContentSize(NSSize(width: Theme.minimum.width, height: Theme.commandWidth))
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Checks a single main-frame URL with the originating system callback.
    ///
    /// - Parameters:
    ///   - url: The proposed return URL.
    ///   - callback: The matcher from this active request.
    /// - Returns: Whether the original app should receive the URL through Authentication Services.
    static func accepts(_ url: URL, matching callback: ASWebAuthenticationSession.Callback) -> Bool {
        guard url.baseURL == nil, url.absoluteString.utf8.count <= WebAddress.limit,
            let scheme = url.scheme?.lowercased(),
            !["http", "file", "data", "about", "javascript", "blob"].contains(scheme),
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.user == nil, parts.password == nil, callback.matchesURL(url)
        else { return false }
        return scheme != "https" || WebAddress(url) != nil
    }

    @objc private func withdraw(_ request: ASWebAuthenticationSessionRequest) {
        guard pending?.uuid == request.uuid else { return }
        // The system keeps every later sign-in waiting until the browser confirms the end of this one.
        cancelCurrent()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, window === panel else { return }
        window = nil
        cancelCurrent()
    }

    /// Returns a cancellation to the originating app and releases this document.
    func cancelCurrent() {
        let request = pending
        pending = nil
        request?.cancelWithError(ASWebAuthenticationSessionError(.canceledLogin))
        dismiss()
    }

    private func dismiss() {
        page?.navigation.finishAuthentication = nil
        page?.close()
        page = nil
        let panel = window
        window = nil
        panel?.delegate = nil
        panel?.close()
    }
}
