import SwiftUI

/// Where a finger is, where it began and how fast it goes, in points of the stage.
struct Finger {
    /// Where the finger came down.
    let start: CGPoint
    /// Where the finger is.
    var location: CGPoint
    /// How fast it goes, in points per second.
    var velocity = CGSize.zero
    /// How long it has been down, by the times of the touch itself.
    ///
    /// A busy app can hear of a finger late, so its own timers can miss a hold.
    var held: TimeInterval = 0

    /// How fast it crossed the screen sideways, in points per second.
    ///
    /// The last moment alone can be slow, because a finger often rests briefly before it leaves. Then the whole way counts.
    var push: CGFloat {
        let whole = held > 0 ? (location.x - start.x) / held : 0
        return abs(velocity.width) > abs(whole) ? velocity.width : whole
    }
}

extension View {
    /// Follows one finger from the moment it lands, also outside the view.
    ///
    /// On iPad a `DragGesture` doesn't report a finger until it moves, so holding still would never open a strip there. Touch events arrive at once.
    func fingerTouch(
        isEnabled: Bool = true, moved: @escaping (Finger) -> Void, up: @escaping (Finger) -> Void,
        lost: @escaping () -> Void = {}
    ) -> some View {
        modifier(FingerTouch(isEnabled: isEnabled, moved: moved, up: up, lost: lost))
    }
}

private struct FingerTouch: ViewModifier {
    let isEnabled: Bool
    let moved: (Finger) -> Void
    let up: (Finger) -> Void
    let lost: () -> Void
    @State private var tracked = Tracked()
    @GestureState private var isDown = false

    /// Not observed: following a finger must not redraw the view by itself.
    private final class Tracked {
        var id: SpatialEventCollection.Event.ID?
        var finger = Finger(start: .zero, location: .zero)
        var time: TimeInterval = 0
        var began: TimeInterval = 0
    }

    func body(content: Content) -> some View {
        content
            .gesture(
                SpatialEventGesture(coordinateSpace: .named(StageView.space))
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged { events in events.forEach(follow) }
                    .onEnded { events in
                        events.forEach(follow)
                        end { up(tracked.finger) }
                    },
                isEnabled: isEnabled
            )
            .onChange(of: isDown) { _, isDown in
                // The system took the touch without a last event.
                if !isDown { end(lost) }
            }
    }

    private func follow(_ event: SpatialEventCollection.Event) {
        // A second finger doesn't count.
        guard tracked.id == nil || tracked.id == event.id else { return }
        if tracked.id != nil { tracked.finger.held = event.timestamp - tracked.began }
        switch event.phase {
        case .active:
            if tracked.id == nil {
                tracked.id = event.id
                tracked.began = event.timestamp
                tracked.finger = Finger(start: event.location, location: event.location)
            } else {
                let seconds = event.timestamp - tracked.time, old = tracked.finger
                if seconds > 0 {
                    // Half old, half new keeps one uneven step from looking like a flick.
                    tracked.finger.velocity.width =
                        old.velocity.width / 2 + (event.location.x - old.location.x) / seconds / 2
                    tracked.finger.velocity.height =
                        old.velocity.height / 2 + (event.location.y - old.location.y) / seconds / 2
                }
                tracked.finger.location = event.location
            }
            tracked.time = event.timestamp
            moved(tracked.finger)
        case .ended: end { up(tracked.finger) }
        case .cancelled: end(lost)
        @unknown default: end(lost)
        }
    }

    private func end(_ action: () -> Void) {
        guard tracked.id != nil else { return }
        tracked.id = nil
        action()
    }
}
