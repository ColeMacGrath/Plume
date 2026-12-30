// plume-allow: only the UIKit edge recognizer leaves taps and scrolling near the side to the website.
import SwiftUI

/// A swipe from the side of the screen: back from the left, forward from the right.
///
/// The system's own edge recognizer leaves every tap and scroll near the side to the website. A view on top would
/// keep them, and many sites put buttons there.
struct EdgeSwipe: UIGestureRecognizerRepresentable {
    /// The window.
    let stage: Stage
    /// Whether it goes to the next page, not to the one before.
    let isForward: Bool
    /// Whether the pages fill the window in the touch layout.
    let isEnabled: Bool

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Priority { Priority() }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = isForward ? .right : .left
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != isEnabled { recognizer.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            let space = NamedCoordinateSpace.named(StageView.space)
            let point = context.converter.location(in: space)
            let moved = context.converter.translation(in: space) ?? .zero
            stage.edgeMoved(
                isForward: isForward, start: CGPoint(x: point.x - moved.x, y: point.y - moved.y), to: point)
        case .ended: stage.edgeReleased(cancelled: false)
        case .cancelled, .failed: stage.edgeReleased(cancelled: true)
        default: break
        }
    }

    /// Lets a swipe from the side go before the page's own scrolling.
    final class Priority: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }

        // The page follows every finger from its first moment, which would otherwise rule this swipe out.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
}
