import SwiftUI

/// Follows the swipe of the main button.
///
/// It moves the finished picture of a page, so the page isn’t laid out again.
struct SlideOffset: ViewModifier {
    /// The window.
    let stage: Stage
    /// Whether this page follows the swipe.
    let isMoving: Bool
    /// Where the page stands before the swipe.
    let start: CGFloat

    func body(content: Content) -> some View { content.offset(x: isMoving ? start + stage.slide : 0) }
}
