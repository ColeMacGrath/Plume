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
    /// Whether the selected element was paused or finished at the last interaction.
    private(set) var paused = false
    @ObservationIgnored private var playback: Task<Void, Never>?
    /// The verified site to display while this window floats.
    private(set) var floatingSite: String?
    @ObservationIgnored private var returnWindow: (() -> Void)?
    /// Verifies a fresh request against the active document.
    @ObservationIgnored var acceptsFloating: ((String) -> Bool)?

    #if DEBUG
        /// Presents only the synthetic compact layout for an offline preview.
        ///
        /// - Parameter restore: The preview window's restore action.
        func sample(restore: @escaping () -> Void) {
            guard page == nil else { return }
            returnWindow = restore
            floatingSite = "birds.example"
            presenting = true
        }
    #endif

    /// Connects the controls to the page they belong to.
    ///
    /// - Parameter view: The web view owned by the tab.
    func attach(_ view: WKWebView) {
        page = view
    }

    /// Expands a playing video only when the person asks from the active window.
    ///
    /// - Parameters:
    ///   - site: A verified site for compact playback, or nil to use full screen.
    ///   - compact: The native window move and its matching restore action.
    func begin(site: String? = nil, compact: ((NSWindow) -> (() -> Void)?)? = nil) {
        guard !presenting, request == nil, let page, let window = NSApplication.shared.keyWindow,
            let content = window.contentView, page.isDescendant(of: content),
            window.isKeyWindow, !page.isHidden, !page.isLoading
        else { return }
        unavailable = false
        request = Task { [weak self, weak page, weak window] in
            guard let page, let window, !Task.isCancelled else { return }
            if let site {
                guard self?.acceptsFloating?(site) == true, !window.styleMask.contains(.fullScreen),
                    await page.requestMediaPlaybackState() == .playing, !Task.isCancelled,
                    self?.acceptsFloating?(site) == true
                else {
                    if !Task.isCancelled { self?.request = nil; self?.unavailable = true }
                    return
                }
            }
            let ready = try? await page.callAsyncJavaScript(
                Self.expand, arguments: ["compact": site != nil], contentWorld: .defaultClient)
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
            if let site {
                guard acceptsFloating?(site) == true, let compact else { restore(); return }
                floatingSite = site
                presenting = true
                guard let undo = compact(window) else {
                    floatingSite = nil
                    presenting = false
                    unavailable = true
                    restore()
                    return
                }
                returnWindow = undo
                didPresent?()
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

    /// Checks playback on hover or acts on the original element after native input.
    ///
    /// - Parameter toggle: Whether the person asked to change playback.
    func updatePlayback(toggle: Bool) {
        guard presenting, floatingSite != nil, let page, !page.isLoading else { return }
        if !toggle && playback != nil { return }
        playback?.cancel()
        playback = Task { [weak self, weak page] in
            guard let page, !Task.isCancelled else { return }
            let result = try? await page.callAsyncJavaScript(
                "return await globalThis.plumePlayback?.(toggle)", arguments: ["toggle": toggle],
                contentWorld: .defaultClient)
            guard !Task.isCancelled, let self, page === self.page, floatingSite != nil else { return }
            playback = nil
            guard let stopped = result as? Bool else {
                end()
                return
            }
            paused = stopped
        }
    }

    /// Returns the video to the document and reverses only a transition started here.
    func end() {
        unavailable = false
        guard presenting || request != nil else { return }
        playback?.cancel()
        playback = nil
        paused = false
        request?.cancel()
        request = nil
        presenting = false
        floatingSite = nil
        let undo = returnWindow
        returnWindow = nil
        undo?()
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
            if (compact) {
                globalThis.plumePlayback = async toggle => {
                    if (!v.isConnected || v.ownerDocument !== document) return null;
                    if (toggle) {
                        if (v.paused || v.ended) await v.play();
                        else v.pause();
                    }
                    return v.paused || v.ended;
                };
            }
            globalThis.plumeRestore = () => {
                for (const [name, value, priority, applied] of saved) {
                    if (style.getPropertyValue(name) === applied) style.setProperty(name, value, priority);
                }
                v.controls = controls;
                delete globalThis.plumePlayback;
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
            v.controls = !compact;
            return true;
        }
        return false;
        """
}
