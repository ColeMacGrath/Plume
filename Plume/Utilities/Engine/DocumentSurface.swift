import WebKit

extension ShieldedPage {
    /// Returns the keyboard to the document after a native question or permission sheet.
    ///
    /// Keep keyboard focus in a text field or another tab if the user has moved there.
    func resumeInput() {
        if shielded { resumesInput = true; return }
        resumesInput = false
        guard let host = unsafe window, host.isKeyWindow, !isHiddenOrHasHiddenAncestor,
            gestureOwner?.canAnswerDevice == true, !(host.firstResponder is NSTextView), host.attachedSheet == nil
        else { return }
        host.makeFirstResponder(self)
    }

    /// Gives the document the keyboard when nothing else in its window has it.
    ///
    /// A field, a button or the tab list keeps the keyboard. A covered document refuses it.
    func takeFreeInput() {
        guard !shielded, let host = unsafe window, host.firstResponder === host, host.attachedSheet == nil,
            !isHiddenOrHasHiddenAncestor
        else { return }
        host.makeFirstResponder(self)
    }
}

/// Reports the web view’s live children again as soon as the native question is gone.
final class DocumentSurface: WKWebView, ShieldedPage {
    #if !PLUME_STORE
        /// The colors that this page shows, which follow the window’s appearance.
        var pageColors: PageColors? {
            didSet { pageColors?.changed(effectiveAppearance) }
        }
    #endif
    /// The page that a tap in this document belongs to.
    weak var gestureOwner: PageNavigation?
    private let pinch = PagePinchSession()
    private var pendingBegin: NSEvent?
    private var zooming = false

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard !shielded, let host = event.window, host.isKeyWindow, let actions = gestureOwner?.takeLinkAction?()
        else { return }
        @MainActor func insert(_ title: String, _ action: (() -> Void)?, replacing identifier: String? = nil) {
            guard let action else { return }
            let item = NSMenuItem(title: title, action: #selector(openLink(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            if let identifier, let previous = menu.items.first(where: { $0.identifier?.rawValue == identifier }) {
                menu.removeItem(previous)
            }
            menu.insertItem(item, at: 0)
        }
        insert(
            String(localized: "Download Linked File"), actions.link,
            replacing: PrivateWebKit.downloadMenuIdentifier(image: false))
        insert(
            String(localized: "Save Image"), actions.image,
            replacing: PrivateWebKit.downloadMenuIdentifier(image: true))
        insert(String(localized: "Open Link in New Tab"), actions.open)
    }

    @objc private func openLink(_ sender: NSMenuItem) {
        let action = sender.representedObject as? () -> Void
        sender.representedObject = nil
        if !shielded { action?() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        cancelPinch()
        gestureOwner?.pull.cancel()
        super.viewWillMove(toWindow: newWindow)
    }

    private func cancelPinch() {
        pinch.cancel()
        pendingBegin = nil
        zooming = false
    }

    override func magnify(with event: NSEvent) {
        guard let host = event.window, host.isKeyWindow, unsafe window === host, !isHiddenOrHasHiddenAncestor,
            !shielded, gestureOwner?.exitWebsite == nil, event.magnification.isFinite
        else {
            cancelPinch()
            return
        }
        let phase = event.phase
        if phase.contains(.began) {
            zooming = false
            pendingBegin = event.magnification == 0 ? event : nil
        }
        defer {
            if !phase.isDisjoint(with: [.ended, .cancelled]) {
                pendingBegin = nil
                zooming = false
            }
        }
        // WebKit needs the original event stream, including the first pointer location,
        // to anchor its compositor zoom in a scrolled view with obscured content insets.
        if !zooming {
            guard pinch.update(event.magnification, phase: phase, in: self, scale: magnification) != nil else { return }
            zooming = true
            if let first = pendingBegin {
                pendingBegin = nil
                super.magnify(with: first)
            }
        }
        super.magnify(with: event)
    }

    private static let pullWorld = WKContentWorld.world(name: "Plume.Pull")

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        guard let pull = gestureOwner?.pull else { return }
        guard acceptsPull, magnification == 1 else { return pull.cancel() }
        guard let question = pull.follow(event) else { return }
        let point = convert(event.locationInWindow, from: nil), covered = obscuredContentInsets
        let width = max(1, bounds.width - covered.left - covered.right)
        let height = max(1, bounds.height - covered.top - covered.bottom)
        callAsyncJavaScript(
            "return await new Promise(send => (\(PagePull.script))(x, y, send))",
            arguments: ["x": (point.x - covered.left) / width, "y": (point.y - covered.top) / height],
            in: nil, in: Self.pullWorld
        ) { [weak pull] result in
            pull?.answer((try? result.get()) as? Bool == true, to: question)
        }
    }

    #if !PLUME_STORE
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            pageColors?.changed(effectiveAppearance)
        }
    #endif

    /// Whether the page had the keyboard before the question came.
    var resumesInput = false
    /// Whether a question keeps every touch away from the page.
    var shielded = false {
        didSet {
            if shielded, !oldValue {
                // Typing meant for the question must never reach the page behind it.
                if let window = unsafe window, let holder = window.firstResponder as? NSView,
                    holder.isDescendant(of: self)
                {
                    window.makeFirstResponder(nil)
                }
            } else if !shielded, resumesInput {
                resumeInput()
            }
        }
    }

    // A late page autofocus must not take input back from a native prompt or command bar.
    override var acceptsFirstResponder: Bool { !shielded && super.acceptsFirstResponder }

    override func becomeFirstResponder() -> Bool {
        !shielded && super.becomeFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard BrowserKeys.reserved(event, loading: gestureOwner?.isLoading == true) else {
            return super.performKeyEquivalent(with: event)
        }
        // A dimmed browser command must not fall through to the document.
        _ = NSApplication.shared.mainMenu?.performKeyEquivalent(with: event)
        return true
    }

    /// The part of the left side that something covers.
    var leadingInset: CGFloat {
        get { obscuredContentInsets.left }
        set {
            guard newValue != obscuredContentInsets.left else { return }
            obscuredContentInsets.left = newValue
        }
    }

    override func isAccessibilityElement() -> Bool {
        !shielded && super.isAccessibilityElement()
    }

    override func accessibilityChildren() -> [Any]? {
        shielded ? [] : super.accessibilityChildren()
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        shielded ? [] : super.accessibilityChildrenInNavigationOrder()
    }

    override func accessibilityVisibleChildren() -> [Any]? {
        shielded ? [] : super.accessibilityVisibleChildren()
    }
}
