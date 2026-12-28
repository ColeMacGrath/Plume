// plume-allow: WebKit reports scrolling through a UIScrollView.
import UIKit

/// One step of a page that scrolls under a finger or coasts.
nonisolated struct PageMotion {
    /// The place before this step, in points.
    let old: CGFloat
    /// The place now.
    let new: CGFloat
    /// The place at the very top of the page.
    let top: CGFloat
}

/// Follows the scrolling of one web page.
///
/// It reports only what a person moves, never a jump that the page makes.
final class PageScroll: NSObject, UIScrollViewDelegate {
    /// Receives every step.
    ///
    /// Keep the work small, since it runs up to 120 times a second.
    var moved: ((PageMotion) -> Void)?
    /// Receives how far two fingers on a trackpad pull the page past its top, and nothing once they let go.
    ///
    /// A finger on the screen has its own gesture.
    var pulled: ((CGFloat?) -> Void)?
    private var last: CGFloat = 0
    private var isTrackpad = false

    /// Remembers where the scroll began.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        last = scrollView.contentOffset.y
        isTrackpad =
            scrollView.panGestureRecognizer.numberOfTouches == 0
            && last <= 1 - scrollView.adjustedContentInset.top
    }

    /// Ends a pull from a trackpad.
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if isTrackpad { pulled?(nil) }
        isTrackpad = false
    }

    /// Reports how far the page moved.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let new = scrollView.contentOffset.y, old = last
        last = new
        guard new != old, scrollView.isTracking || scrollView.isDecelerating else { return }
        if isTrackpad { pulled?(max(0, -scrollView.adjustedContentInset.top - new)) }
        moved?(PageMotion(old: old, new: new, top: -scrollView.adjustedContentInset.top))
    }
}

/// What the touch interface needs from the web view of a page.
protocol TouchPage: ShieldedPage {
    /// The edges that Plume’s controls or the system cover. The page keeps its content clear of them.
    var covered: UIEdgeInsets { get set }
    /// How far the end of the page can scroll up from the bottom edge, for controls that float over it.
    var room: CGFloat { get set }
    /// Receives the page’s scrolling.
    var moved: ((PageMotion) -> Void)? { get set }
    /// Receives how far two fingers on a trackpad pull the page past its top, and nothing once they let go.
    var pulled: ((CGFloat?) -> Void)? { get set }
    /// Whether the page and everything that scrolls inside it under a finger stand at their top.
    ///
    /// Only there does pulling down mean something else than scrolling.
    ///
    /// - Parameter point: The finger, in the window.
    /// - Returns: False if a list inside the page can still scroll up.
    func isAtTop(under point: CGPoint) -> Bool
    /// Opens the system’s bar for finding text on the page.
    func find()
    /// Returns what the share sheet needs to put the page on the Home Screen.
    ///
    /// - Parameter url: The address that is being shared.
    /// - Returns: The page itself, or nil when it moved on, isn’t secure or belongs to private browsing.
    func shared(as url: URL) -> Any?
}
