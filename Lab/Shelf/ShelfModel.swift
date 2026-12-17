import CoreGraphics
import Foundation
import Observation

/// State and input logic for the step 1.4 shelf magnification experiment.
@Observable
final class ShelfModel {
    /// The sample sites shown on the shelf.
    let sites = GenieSite.all
    /// The tunable sizes, spacing, reach, and time constants.
    var tuning = ShelfTuning()
    /// Whether icons remain at rest size for Reduce Motion.
    ///
    /// The floating site name still appears above the pointed or focused icon.
    var isCalm = false

    /// Closed-form exponential smoothing state for pointer tracking and growth.
    ///
    /// Excluded from observation so high-rate pointer events do not invalidate SwiftUI between display frames; the active
    /// `TimelineView` reads the latest state once per display refresh while ``isMoving`` is `true`.
    @ObservationIgnored private(set) var motion = ShelfMotion(position: ShelfRow.size.width / 2)
    /// Monotonic counter incremented when a motion change finishes instantaneously without unpausing the timeline.
    private(set) var settledRevision = 0
    /// Whether the shelf is actively animating toward its target.
    ///
    /// The timeline stays paused and zero frames render while this is `false`.
    private(set) var isMoving = false
    /// The index of the icon currently being pressed.
    ///
    /// This value is `nil` when no icon is pressed.
    private(set) var pressed: Int?
    /// The index of the icon currently focused by the keyboard.
    ///
    /// This value is `nil` when the pointer was used last or the shelf is not focused.
    private(set) var chosen: Int?
    /// The sample site that was opened most recently.
    ///
    /// This value is `nil` until a site is activated.
    private(set) var opened: GenieSite?

    @ObservationIgnored private var last = 0
    @ObservationIgnored private var isPointing = false
    @ObservationIgnored private var motionTask: Task<Void, Never>?

    /// Returns the laid-out icon positions and sizes at a given timestamp.
    ///
    /// - Parameter moment: Timestamp at which to evaluate the smoothed shelf motion.
    /// - Returns: The shelf layout for `moment`.
    func layout(at moment: Date) -> ShelfLayout {
        let state = motion.state(at: moment)
        return ShelfLayout(
            count: sites.count, pointer: state.position, growth: isCalm ? 0 : state.growth, width: ShelfRow.size.width,
            tuning: tuning)
    }

    /// Updates magnification for a pointer location inside the shelf row.
    ///
    /// - Parameter place: Pointer position in the shelf row's local coordinates, or `nil` when the pointer leaves.
    /// - Returns: `true` when the pointer hit the glass plate or a rising icon; `false` otherwise.
    @discardableResult
    func point(at place: CGPoint?) -> Bool {
        let now = Date.now
        let current = layout(at: now)
        let hit = place.flatMap { covers($0, in: current) ? $0 : nil }
        isPointing = hit != nil
        guard let hit else {
            calm(at: now)
            return false
        }
        chosen = nil
        last = current.index(at: hit.x) ?? last
        let changed = motion.grow(around: hit.x, at: now, tuning: tuning)
        run(changed: changed)
        return true
    }

    /// Tracks the icon currently under a pressed pointer.
    ///
    /// - Parameter place: Pointer position in the shelf row's local coordinates.
    func press(at place: CGPoint) {
        point(at: place)
        pressed = index(at: place)
    }

    /// Opens the icon under the pointer at the moment the press ends.
    ///
    /// Icons shift under the pointer as they grow, so activation uses the release position rather than the press-down icon.
    /// Releasing outside the shelf opens nothing.
    ///
    /// - Parameter place: Release position in the shelf row's local coordinates.
    func release(at place: CGPoint) {
        pressed = nil
        if let index = index(at: place) { open(index) }
    }

    /// Opens the site at the given index.
    ///
    /// - Parameter index: Zero-based index into ``sites``.
    func open(_ index: Int) {
        guard sites.indices.contains(index) else { return }
        opened = sites[index]
    }

    /// Updates keyboard focus styling and magnification when focus enters or leaves the shelf.
    ///
    /// Keyboard focus always keeps an active icon selected while the row is focused so the focus ring stays visible and
    /// Return or Space remains active.
    ///
    /// - Parameter isFocused: Whether the shelf row currently holds keyboard focus.
    func focus(_ isFocused: Bool) {
        if isFocused && !sites.isEmpty {
            isPointing = false
            chosen = last
            calm(at: .now)
        } else {
            chosen = nil
            if !isPointing { calm(at: .now) }
        }
    }

    /// Focuses and magnifies a specific icon index for keyboard navigation or preview launch arguments.
    ///
    /// - Parameter index: Zero-based index into ``sites``.
    func select(_ index: Int) {
        guard sites.indices.contains(index) else { return }
        last = index
        chosen = index
        isPointing = false
        calm(at: .now)
    }

    /// Moves keyboard focus left or right by the requested number of icons, clamped to the ends.
    ///
    /// - Parameter steps: Negative to move leading, positive to move trailing.
    func move(by steps: Int) {
        guard !sites.isEmpty else { return }
        let target = min(max(last + steps, 0), sites.count - 1)
        select(target)
    }

    /// Cancels any pending settlement task when the view disappears.
    func stop() {
        motionTask?.cancel()
        motionTask = nil
        isMoving = false
    }

    /// Sweeps a synthetic pointer back and forth across the shelf at 1 Hz (two full-width passes per second), then leaves.
    ///
    /// Used by the `-lab-sweep` launch argument for Animation Hitches profiling.
    ///
    /// - Parameter seconds: Total duration of the sweep in seconds. Non-positive values return immediately.
    func sweep(for seconds: Double) async {
        guard seconds > 0 else { return }
        let start = Date.now
        while !Task.isCancelled, Date.now.timeIntervalSince(start) < seconds {
            let angle = Date.now.timeIntervalSince(start) * 2 * .pi
            point(at: CGPoint(x: ShelfRow.size.width / 2 + 340 * sin(angle), y: 130))
            guard (try? await Task.sleep(for: .milliseconds(4))) != nil else { break }
        }
        guard !Task.isCancelled else { return }
        point(at: nil)
    }

    /// Returns to the keyboard-chosen icon, or shrinks smoothly to rest when none is chosen.
    private func calm(at now: Date) {
        let changed: Bool
        if let chosen {
            let center = ShelfLayout.center(
                of: chosen, count: sites.count, width: ShelfRow.size.width, tuning: tuning)
            changed = motion.grow(around: center, at: now, tuning: tuning)
        } else {
            changed = motion.rest(at: now, tuning: tuning)
        }
        run(changed: changed)
    }

    private func index(at place: CGPoint) -> Int? {
        let current = layout(at: .now)
        return covers(place, in: current) ? current.index(at: place.x) : nil
    }

    /// Returns whether a point hits either the glass plate or an icon rising above it.
    private func covers(_ place: CGPoint, in layout: ShelfLayout) -> Bool {
        guard layout.covers(place.x) else { return false }
        let height = ShelfRow.size.height - place.y
        guard height > ShelfRow.plateHeight else { return height >= 0 }
        return layout.index(at: place.x).map { height <= ShelfRow.floor + layout.icons[$0].side } ?? false
    }

    /// Keeps the animation timeline unpaused until the shelf settles, then stops completely.
    private func run(changed: Bool) {
        guard changed else { return }
        guard motion.end > .now else {
            if !isMoving { settledRevision &+= 1 }
            return
        }
        guard !isMoving else { return }
        isMoving = true
        motionTask?.cancel()
        motionTask = Task { [weak self] in
            defer {
                if let self, !Task.isCancelled {
                    self.isMoving = false
                    self.motionTask = nil
                }
            }
            while let self, !Task.isCancelled {
                let remaining = self.motion.end.timeIntervalSinceNow
                guard remaining > 0 else { break }
                try? await Task.sleep(for: .seconds(remaining))
            }
        }
    }
}
