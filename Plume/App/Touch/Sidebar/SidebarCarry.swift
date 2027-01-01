// plume-allow: only a UIKit recognizer can decide before a list scrolls and leave a long press alone.
import SwiftUI

/// Pulls a tab out of the sidebar and over the page, where it opens beside the one that is there.
///
/// The system’s own recognizer decides before a list scrolls, and leaves taps and the menu of a long press alone. A
/// finger that rests first lifts the tab with ``SidebarLift`` instead.
struct SidebarCarry: UIGestureRecognizerRepresentable {
    /// The tab under the finger.
    let tab: TouchTab
    /// The window.
    let stage: Stage
    /// Whether the row is on its way, for a tab that has one.
    var dragging: Binding<Bool>?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Direction { Direction() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            stage.sidebarCarried(tab, to: context.converter.location(in: .named(StageView.space)))
            if stage.carry?.tab === tab { dragging?.wrappedValue = true }
        case .ended: finish(cancelled: false)
        case .cancelled, .failed: finish(cancelled: true)
        default: break
        }
    }

    private func finish(cancelled: Bool) {
        stage.sidebarDropped(cancelled: cancelled)
        dragging?.wrappedValue = false
    }

    /// Begins only toward the page, so a finger that goes up or down scrolls the list.
    final class Direction: NSObject, UIGestureRecognizerDelegate {
        private var touched = ContinuousClock.now

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touched = .now
            return true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            guard ContinuousClock.now - touched < .seconds(Feel.rest) else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x > abs(speed.y)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool { other is UIPanGestureRecognizer }
    }
}
