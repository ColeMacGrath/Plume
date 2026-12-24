import SwiftUI

extension EnvironmentValues {
    /// Space the window reserves at the left edge of the live document.
    @Entry var documentInset: CGFloat = 0
}

/// The borrowed page, sized by SwiftUI.
struct PageView: NSViewRepresentable {
    /// The tab that lends the page.
    let model: BrowserModel
    /// Whether the window is asking for a decision in place of the web content.
    var covered = false
    /// Whether a native decision temporarily owns the accessible reading order.
    var shielded = false
    /// Width covered by window controls in the page’s coordinate space.
    var inset: CGFloat = 0

    func makeNSView(context: Context) -> NSView {
        model.navigation.makeFullScreenNotice = { site, secure, exit in
            let notice = NSHostingView(rootView: FullScreenNotice(site: site, secure: secure, exit: exit))
            notice.setAccessibilityLabel(String(localized: "Website full screen"))
            return notice
        }
        // One host per presentation. Retiring a split slot must not detach the
        // tab’s live document from the new single-page presentation.
        let document = model.open()
        let host = PageHost(frame: document.bounds)
        host.offer = { [weak model] in model?.takeInput() }
        document.removeFromSuperview()
        document.autoresizingMask = [.width, .height]
        document.frame = host.bounds
        host.document = document as? any ShieldedPage
        host.addSubview(document)
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        guard let host = host as? PageHost else { return }
        // Full screen lends the document to another window. It must still know that a question covers it.
        let document = host.document
        document?.shielded = shielded
        document?.leadingInset = inset
        host.concealed =
            covered || model.navigation.failure != nil || model.phase == .failed
            || (shielded && document == nil)
        host.open = !shielded && !host.concealed && !host.subviews.isEmpty
    }

    /// Carries a document and offers it the keyboard each time it appears or is uncovered.
    private final class PageHost: NSView {
        /// The live document, even while another window shows it, until another presentation takes it.
        weak var document: (any ShieldedPage)? {
            get {
                if let other = unsafe lent?.superview as? PageHost, other !== self { return nil }
                return lent
            }
            set { lent = newValue }
        }
        private weak var lent: (any ShieldedPage)?
        /// Whether whatever stands here must not be seen.
        var concealed = false {
            didSet { subviews.first?.isHidden = concealed }
        }
        /// Offers the keyboard to the document.
        var offer: (() -> Void)?
        /// Whether a person can use the document now.
        var open = false {
            didSet { if open, !oldValue, unsafe window != nil { offer?() } }
        }

        // The document returns from full screen without a SwiftUI update.
        override func didAddSubview(_ subview: NSView) {
            super.didAddSubview(subview)
            subview.isHidden = concealed
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if open, unsafe window != nil { offer?() }
        }
    }
}
