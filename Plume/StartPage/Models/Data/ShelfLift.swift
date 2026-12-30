import CoreGraphics
import Foundation

/// A pin that a drag holds above the shelf.
///
/// It works in the shelf’s own coordinates and never touches the saved order. The window changes that once, after the drag.
nonisolated struct ShelfLift: Equatable, Sendable {
    /// The pin under the pointer.
    let id: UUID
    /// The pins of the visible page when this one was picked up, in their order.
    let page: [UUID]
    /// Where the pin left the shelf, counted on the visible page.
    let origin: Int
    /// The distance from the pointer to the middle of the pin.
    let grip: CGSize
    /// The middle of the pin while it follows the pointer.
    private(set) var center: CGPoint
    /// The place that would receive the pin, or nil when letting go removes it.
    private(set) var slot: Int?

    /// Whether letting go takes the pin off the shelf.
    var removing: Bool { slot == nil }

    /// Picks up a pin.
    ///
    /// - Parameters:
    ///   - id: The pin.
    ///   - page: The pins of the visible page in their order, including this one.
    ///   - origin: Its place on the visible page.
    ///   - center: The middle of the pin where it stood.
    ///   - pointer: Where the button went down.
    init(id: UUID, page: [UUID], origin: Int, center: CGPoint, pointer: CGPoint) {
        self.id = id
        self.page = page
        self.origin = origin
        self.center = center
        grip = CGSize(width: center.x - pointer.x, height: center.y - pointer.y)
        slot = origin
    }

    /// Follows the pointer.
    ///
    /// A pin has to leave the plate by most of its own size before it counts as removed, and to come closer than that to
    /// count again. A hand that isn’t quite steady at the limit doesn’t make it flicker.
    ///
    /// - Parameters:
    ///   - pointer: The pointer’s position.
    ///   - count: How many pins the visible page shows, including this one.
    ///   - plate: The glass plate at rest with all of them.
    ///   - bounds: The visible page area, which the pin never leaves.
    ///   - tuning: The sizes from Settings.
    /// - Returns: Whether the pin’s place changed.
    mutating func follow(
        _ pointer: CGPoint, count: Int, plate: CGRect, bounds: CGRect, tuning: ShelfTuning
    ) -> Bool {
        guard pointer.x.isFinite, pointer.y.isFinite, count > 0 else { return false }
        let half = tuning.largest / 2
        let room = bounds.insetBy(dx: min(half, bounds.width / 2), dy: min(half, bounds.height / 2))
        center = CGPoint(
            x: min(max(pointer.x + grip.width, room.minX), room.maxX),
            y: min(max(pointer.y + grip.height, room.minY), room.maxY))
        let away = hypot(
            max(plate.minX - center.x, 0, center.x - plate.maxX), max(plate.minY - center.y, 0, center.y - plate.maxY))
        let limit = tuning.rest * (removing ? 0.45 : 0.7)
        let step = tuning.rest + tuning.gap
        let first = plate.midX - Double(count - 1) * step / 2
        let nearest = Int(min(max(((center.x - first) / step).rounded(), 0), Double(count - 1)))
        let next = away > limit ? nil : nearest
        guard next != slot else { return false }
        slot = next
        return true
    }

    /// Whether the visible page is still the one this pin was taken from.
    ///
    /// Another window or a synced change can move, add or remove pins during a drag, and a resize can show others.
    /// The places in this value then mean nothing.
    ///
    /// - Parameter pins: The pins of the visible page now.
    /// - Returns: False once anything changed, and the drag has to end without an effect.
    func fits(_ pins: [UUID]) -> Bool { pins == page }

    /// The place of another pin while this one is in the air.
    ///
    /// - Parameter index: The other pin’s place on the visible page before the drag.
    /// - Returns: Its place with a gap at ``slot``, or without one while the pin is off the shelf.
    func place(of index: Int) -> Int {
        let closed = index > origin ? index - 1 : index
        guard let slot else { return closed }
        return closed >= slot ? closed + 1 : closed
    }
}
