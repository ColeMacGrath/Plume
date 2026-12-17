import AppKit
import Observation
import WebKit

/// Enlarges one playing main-frame video inside a browser-controlled window.
@Observable final class VideoPresentation: NSObject {
    /// Yields competing keyboard shortcuts to the native exit control.
    @ObservationIgnored var didPresent: (() -> Void)?
    /// Whether to keep the site identity and native exit control above the video.
    private(set) var presenting = false
    /// Whether the last explicit request found no eligible playing video.
    private(set) var unavailable = false

    @ObservationIgnored private weak var page: WKWebView?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var request: Task<Void, Never>?
    private var ownsFullScreen = false

    /// Connects the controls to the page they belong to.
    ///
    /// - Parameter view: The web view owned by the tab.
    func attach(_ view: WKWebView) {
        page = view
    }

    /// Expands a playing video only when the person asks from the active window.
    func begin() {
        guard !presenting, request == nil, let page, let window = NSApplication.shared.keyWindow,
            let content = window.contentView, page.isDescendant(of: content),
            window.isKeyWindow, !page.isHidden, !page.isLoading
        else { return }
        unavailable = false
        request = Task { [weak self, weak page, weak window] in
            guard let page, let window, !Task.isCancelled else { return }
            let ready = try? await page.callAsyncJavaScript(Self.expand, contentWorld: .defaultClient)
            guard !Task.isCancelled, let self else { return }
            request = nil
            guard ready as? Bool == true else {
                unavailable = true
                return
            }
            guard page === self.page, let content = window.contentView, page.isDescendant(of: content),
                window.isKeyWindow,
                !page.isHidden, !page.isLoading
            else {
                restore()
                return
            }
            self.window = window
            presenting = true
            didPresent?()
            ownsFullScreen = !window.styleMask.contains(.fullScreen)
            NotificationCenter.default.addObserver(
                self, selector: #selector(didExit(_:)), name: NSWindow.didExitFullScreenNotification, object: window)
            if ownsFullScreen { window.toggleFullScreen(nil) }
        }
    }

    /// Returns the video to the document and reverses only a transition started here.
    func end() {
        unavailable = false
        guard presenting || request != nil else { return }
        request?.cancel()
        request = nil
        presenting = false
        NotificationCenter.default.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: window)
        restore()
        if ownsFullScreen, let window, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        window = nil
        ownsFullScreen = false
    }

    @objc private func didExit(_ notification: Notification) {
        ownsFullScreen = false
        end()
    }

    private func restore() {
        page?.callAsyncJavaScript(
            "globalThis.plumeRestore?.()", arguments: [:], in: nil,
            in: .defaultClient, completionHandler: nil)
    }

    private static let expand = """
        const videos = document.getElementsByTagName('video');
        for (let i = 0; i < Math.min(100, videos.length); i++) {
            const v = videos[i];
            if (v.paused || v.ended || !v.videoWidth || !v.getClientRects().length) continue;
            const style = v.style;
            const saved = [];
            const controls = v.controls;
            globalThis.plumeRestore = () => {
                for (const [name, value, priority, applied] of saved) {
                    if (style.getPropertyValue(name) === applied) style.setProperty(name, value, priority);
                }
                if (!controls) v.controls = false;
                delete globalThis.plumeRestore;
            };
            for (const [name, value] of Object.entries({
                position:'fixed', top:'0', left:'0', width:'100vw', height:'100vh',
                'max-width':'none', 'max-height':'none', 'object-fit':'contain',
                'background-color':'black', 'z-index':'2147483647'
            })) {
                const previous = style.getPropertyValue(name), priority = style.getPropertyPriority(name);
                style.setProperty(name, value, 'important');
                saved.push([name, previous, priority, style.getPropertyValue(name)]);
            }
            v.controls = true;
            return true;
        }
        return false;
        """
}
