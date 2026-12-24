import AppKit

/// Lends one Chromium page to a separate full-screen window while its website asks for the whole display.
///
/// WebKit provides such a window itself. This one follows the same rules: Plume's own notice stays
/// above the page, Escape never reaches the website first and the page returns to its tab at the end.
final class ChromiumFullScreen: NSObject, NSWindowDelegate {
    private let page: ChromiumView
    private let window: NSWindow
    private let stage = NSView()
    private weak var home: NSView?
    private weak var owner: NSWindow?
    private let notice: NSView
    private let ended: () -> Void
    private var entered = false
    private var leaving = false
    /// Keeps the window's owner until macOS finishes the transition, even if the tab closes first.
    private var presenting: ChromiumFullScreen?

    /// Moves the page into a window that covers the page's current place, then expands it.
    ///
    /// Fails when the page isn't in a window.
    ///
    /// - Parameters:
    ///   - page: The visible page. It must be inside a window.
    ///   - notice: Native controls naming the site.
    ///   - ended: Called once, after the page is back in its tab or its window has gone.
    init?(page: ChromiumView, notice: NSView, ended: @escaping () -> Void) {
        guard let owner = page.host, let home = unsafe page.superview else { return nil }
        self.page = page
        self.owner = owner
        self.home = home
        self.notice = notice
        self.ended = ended
        let frame = owner.convertToScreen(page.convert(page.bounds, to: nil))
        window = NSWindow(
            contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.title = String(localized: "Website full screen")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary, .fullScreenDisallowsTiling]
        window.delegate = self
        window.contentView = stage
        window.setFrame(frame, display: false)
        place(page, in: stage)
        page.onEscape = { [weak self] in self?.leave() }
        presenting = self
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(page)
        window.toggleFullScreen(nil)
    }

    /// Returns to the tab, after the window finishes expanding if it hasn't yet.
    func leave() {
        guard !leaving else { return }
        leaving = true
        notice.removeFromSuperview()
        if entered { window.toggleFullScreen(nil) }
    }

    /// Leaves without returning the page, as when its tab closes or presents it elsewhere.
    func abandon() {
        home = nil
        leave()
    }

    private func place(_ view: NSView, in container: NSView) {
        view.removeFromSuperview()
        view.autoresizingMask = [.width, .height]
        view.frame = container.bounds
        container.addSubview(view)
    }

    private func finish() {
        page.onEscape = nil
        window.delegate = nil
        if unsafe page.superview === stage {
            if let home { place(page, in: home) } else { page.removeFromSuperview() }
        }
        window.orderOut(nil)
        window.close()
        presenting = nil
        if let owner, home != nil {
            owner.makeKeyAndOrderFront(nil)
            owner.makeFirstResponder(page)
        }
        ended()
    }

    // MARK: NSWindowDelegate

    func windowDidEnterFullScreen(_ notification: Notification) {
        entered = true
        guard !leaving else { return window.toggleFullScreen(nil) }
        notice.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(notice, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            notice.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            notice.topAnchor.constraint(equalTo: stage.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        leaving = true
        notice.removeFromSuperview()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        // AppKit orders the window in again after this call, so close it on the next turn.
        Task { finish() }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { finish() }

    func windowDidFailToExitFullScreen(_ window: NSWindow) { finish() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        leave()
        return false
    }
}
