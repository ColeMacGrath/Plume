// plume-allow: WebKit’s view scrolls and avoids the keyboard through UIKit.
import WebKit

extension ShieldedPage {
    /// Returns input to the document after a native question.
    ///
    /// A page never opens the keyboard by itself here.
    func resumeInput() {
        guard !shielded else { resumesInput = true; return }
        resumesInput = false
    }

    /// Does nothing, because an iPhone or iPad gives the page its input when the person touches it.
    func takeFreeInput() {}
}

/// The web view of one page on iPhone and iPad.
///
/// While a native question covers the page, the page gets no touches, no keyboard and no VoiceOver focus.
final class DocumentSurface: WKWebView, TouchPage {
    /// The page that a tap in this document belongs to.
    weak var gestureOwner: PageNavigation?
    /// Whether the page had the keyboard before the question came.
    var resumesInput = false

    /// Whether a question keeps every touch away from the page.
    var shielded = false {
        didSet {
            guard shielded != oldValue else { return }
            // Typing meant for the question must never reach the page behind it.
            if shielded { endEditing(true) }
            accessibilityElementsHidden = shielded
            isUserInteractionEnabled = !shielded
            if !shielded, resumesInput { resumeInput() }
        }
    }

    /// Runs each time the page comes on screen.
    var appeared: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            keyboard = nil
            keyboardHeight = 0
            return
        }
        keyboard = NotificationCenter.default.addObserver(of: UIScreen.self, for: .keyboardWillChangeFrame) {
            [weak self] in
            self?.makeRoom(for: $0)
        }
        appeared?()
    }

    override var canBecomeFirstResponder: Bool { !shielded && super.canBecomeFirstResponder }

    /// Takes the keyboard, unless the search just opened and nobody touched the page since.
    override func becomeFirstResponder() -> Bool {
        // The system closes its search before it asks `canBecomeFirstResponder`, so the answer has to come here.
        if let searched, .now - searched < .seconds(3), findInteraction?.isFindNavigatorVisible == true { return false }
        return super.becomeFirstResponder()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        // A tap on plain text needn't request the keyboard. Close Find explicitly, but only for
        // a touch in the document. Hover, layout probes and the navigator's own buttons also hit-test.
        if event?.type == .touches, !shielded, target?.isDescendant(of: scrollView) == true {
            searched = nil
            if let findInteraction, findInteraction.isFindNavigatorVisible {
                findInteraction.dismissFindNavigator()
            }
        }
        return target
    }

    // MARK: Touch interface

    private lazy var scroll: PageScroll = {
        let scroll = PageScroll()
        // Plume says which edges are covered. The system’s own guess would change while a page moves or shrinks.
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = scroll
        isFindInteractionEnabled = true
        return scroll
    }()

    /// Hears how the page scrolls.
    var moved: ((PageMotion) -> Void)? {
        get { scroll.moved }
        set { scroll.moved = newValue }
    }

    /// The sides of the page that the bar and the safe areas cover.
    var covered: UIEdgeInsets {
        get { obscuredContentInsets }
        set {
            guard newValue != obscuredContentInsets else { return }
            let wasAtTop = isAtTop
            obscuredContentInsets = newValue
            insetContent()
            if wasAtTop { scrollView.contentOffset.y = -newValue.top }
        }
    }

    /// The free space the page keeps under its end.
    var room: CGFloat = 0 {
        didSet { if room != oldValue { insetContent() } }
    }

    // MARK: Keyboard

    private var keyboard: NotificationCenter.ObservationToken?
    /// How much of the page the keyboard hides, from its bottom edge.
    private var keyboardHeight: CGFloat = 0 {
        didSet { if keyboardHeight != oldValue { insetContent() } }
    }

    /// Lets a page scroll until its last field stands above the keyboard.
    ///
    /// Its own size doesn’t change.
    private func insetContent() {
        var insets = obscuredContentInsets
        insets.bottom = max(insets.bottom, room, keyboardHeight)
        scrollView.contentInset = insets
    }

    private func makeRoom(for message: UIResponder.KeyboardWillChangeFrameMessage) {
        let frame = convert(message.endFrame, from: message.screen.coordinateSpace)
        // A small floating keyboard on iPad doesn’t reach the bottom, and the person can move it out of the way.
        let isDocked = frame.maxY >= bounds.maxY - 1 && frame.minY < bounds.maxY && frame.width >= bounds.width / 2
        keyboardHeight = isDocked ? bounds.maxY - frame.minY : 0
    }

    /// Hears two fingers on a trackpad that pull the page past its top.
    var pulled: ((CGFloat?) -> Void)? {
        get { scroll.pulled }
        set { scroll.pulled = newValue }
    }

    /// Whether the page stands at its beginning.
    private var isAtTop: Bool { scrollView.isAtTop }

    func isAtTop(under point: CGPoint) -> Bool { isScrolledToTop(under: point) }

    /// When the search was asked for, until the next touch on the page.
    private var searched: ContinuousClock.Instant?

    /// Opens the system’s own search in the page.
    ///
    /// Two things can still give the page the keyboard right after, which would close the search again: WebKit answers a
    /// tap late, because a second one could follow, and SwiftUI returns the keyboard once a card closes. For three
    /// seconds only a new touch may do that. Later the page can also take it for VoiceOver or a key.
    func find() {
        searched = .now
        findInteraction?.presentFindNavigator(showingReplace: false)
    }

    // Private browsing uses temporary storage. A page from there leaves nothing behind unless its address is shared.
    func shared(as url: URL) -> Any? {
        guard self.url == url, url.scheme?.lowercased() == "https", !isLoading,
            configuration.websiteDataStore.isPersistent
        else { return nil }
        return self
    }
}

extension UIScrollView {
    /// Whether it stands at its beginning.
    fileprivate var isAtTop: Bool { contentOffset.y <= 1 - adjustedContentInset.top }
}

extension WKWebView {
    /// Whether nothing under a finger can scroll up any more.
    ///
    /// WebKit gives each scrolling part of a page, such as a list of messages, its own scroll view.
    ///
    /// - Parameter point: The finger, in the window.
    /// - Returns: False if a list inside the page can still scroll up.
    func isScrolledToTop(under point: CGPoint) -> Bool {
        var view = hitTest(convert(point, from: nil), with: nil)
        while let part = view, part !== self {
            if let part = part as? UIScrollView, !part.isAtTop { return false }
            view = part.superview
        }
        return scrollView.isAtTop
    }
}
