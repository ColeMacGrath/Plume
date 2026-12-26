// plume-allow: holds the web view, which is a UIView.
import UIKit
import WebKit

/// Holds the web view of a tab and continues the page’s color beside it.
///
/// WebKit covers an obscured side with a plain panel. So the page only gets the width it can use, and this view
/// shows the page’s own background next to the camera of an iPhone Duo or in landscape.
final class PageContainer: UIView {
    /// The page, for as long as no other container took it.
    private weak var document: UIView?
    private var color: NSKeyValueObservation?

    /// The part of each side that the page leaves free.
    ///
    /// The top and bottom stay under the page.
    var sides = UIEdgeInsets.zero {
        didSet { if sides != oldValue { setNeedsLayout() } }
    }

    /// Takes a page out of its old container.
    ///
    /// - Parameter document: The page.
    init(_ document: UIView) {
        super.init(frame: .zero)
        document.removeFromSuperview()
        document.autoresizingMask = []
        addSubview(document)
        self.document = document
        color = (document as? WKWebView)?.observe(\.underPageBackgroundColor, options: [.initial, .new]) {
            [weak self] page, _ in
            MainActor.assumeIsolated { self?.backgroundColor = page.underPageBackgroundColor }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// The page that is still in this container.
    var page: (any TouchPage)? { document?.superview === self ? document as? any TouchPage : nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let document, document.superview === self else { return }
        document.frame = bounds.inset(by: UIEdgeInsets(top: 0, left: sides.left, bottom: 0, right: sides.right))
    }
}
