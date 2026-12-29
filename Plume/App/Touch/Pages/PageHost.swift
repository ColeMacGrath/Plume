// plume-allow: holds the web view, which is a UIView.
import SwiftUI

/// Puts the live web view of a tab on the stage.
///
/// SwiftUI’s own `WebView` can’t keep a tab’s state or open its new windows, so this small bridge stays.
struct PageHost: UIViewRepresentable {
    /// The tab.
    let tab: TouchTab
    /// Its page.
    let model: BrowserModel
    /// What covers the page’s edges.
    let covered: EdgeInsets
    /// How far the end of the page can scroll up from the bottom edge.
    let room: CGFloat
    /// Whether a native question owns the touch and the reading order.
    let isShielded: Bool
    /// Whether something else on the stage owns the reading order.
    ///
    /// A web page describes itself from its own process, so the native view is told too, not only SwiftUI.
    let isUnread: Bool
    /// Receives the page’s scrolling, absent for a page out of use.
    let moved: ((PageMotion) -> Void)?
    /// Receives two fingers on a trackpad that pull the page down, absent for a page out of use.
    let pulled: ((CGFloat?) -> Void)?

    func makeUIView(context: Context) -> PageContainer {
        // One container for each presentation. An old one must not take the page away from the new one.
        PageContainer(model.open())
    }

    func updateUIView(_ host: PageContainer, context: Context) {
        guard let document = host.page else { return }
        if tab.document !== document { tab.document = document }
        let isLeftToRight = context.environment.layoutDirection == .leftToRight
        host.sides = UIEdgeInsets(
            top: 0, left: isLeftToRight ? covered.leading : covered.trailing, bottom: 0,
            right: isLeftToRight ? covered.trailing : covered.leading)
        document.covered = UIEdgeInsets(top: covered.top, left: 0, bottom: covered.bottom, right: 0)
        document.room = room
        document.shielded = isShielded
        if host.accessibilityElementsHidden != isUnread { host.accessibilityElementsHidden = isUnread }
        document.moved = moved
        document.pulled = pulled
    }
}
