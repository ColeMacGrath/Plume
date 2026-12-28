import SwiftUI

/// The strip of actions beside a button, and the key that pops out of it.
struct StripGeometry: Equatable {
    /// How far a finger may be from an item and still choose it.
    static let near: CGFloat = 46

    /// The distance from one item to the next.
    ///
    /// Seven items take the room of six.
    let step: CGFloat
    /// The glass behind the items.
    let panel: DropFrame
    /// The middle of each item.
    let slots: [CGPoint]
    /// Where the strip comes from.
    let anchor: CGPoint
    /// The direction in which an item pops out.
    let outward: CGVector
    /// The size of the window.
    let bounds: CGSize
    /// Whether it stands over the other end of the address.
    let isFar: Bool
    /// How far from the edge a finger still chooses.
    private let reach: CGFloat
    /// Where the selected item may go, from left to right.
    ///
    /// It ends at a fold.
    private let sides: ClosedRange<CGFloat>

    /// A far strip belongs to the address and stands over its other end, for the other hand.
    init(count: Int, control: BarControl, bar: BarGeometry, isFar: Bool = false, plus: CGPoint? = nil) {
        let distance: CGFloat = 86, address = bar.rest(.main)
        // The full address of a closed iPhone Duo has room for a strip above it, like on any iPhone.
        let isAbove = plus != nil || control == .main && bar.isAddressFull
        if isAbove {
            anchor = plus ?? address.center
            outward = CGVector(dx: 0, dy: -1)
        } else if isFar {
            let out: CGFloat = -bar.outward.dx, end = address.center.x - out * (address.size.width / 2 - 28)
            outward = CGVector(dx: out, dy: 0)
            anchor = CGPoint(x: end - out * distance, y: address.center.y)
        } else {
            anchor = bar.anchor(control)
            outward = bar.outward
        }
        bounds = bar.size
        step = count > 6 ? 48 : 56
        self.isFar = isFar && !isAbove
        if let fold = bar.fold, fold.height > fold.width {
            sides = anchor.x >= fold.midX ? fold.maxX...bar.size.width : 0...fold.minX
        } else {
            sides = 0...bar.size.width
        }
        let half = CGFloat(count) * step / 2 + 5
        let flat = outward.dy != 0
        var low: CGFloat = 12, high = (flat ? bar.size.width : bar.size.height) - 12
        if !flat { low = max(low, bar.insets.top + 6) }
        // Beside the round buttons, not over them.
        if isAbove, plus == nil {
            low = address.center.x - address.size.width / 2; high = address.center.x + address.size.width / 2
        }
        // The address lies beside the strips. The items start above it, so holding still never lands on one.
        if !flat { high = address.center.y - address.size.height / 2 - 12 }
        reach = !flat && control == .main ? abs(anchor.x - address.center.x) + address.size.width / 2 + 60 : 246
        // A strip never lies across the fold of a partly folded iPhone Duo.
        if let fold = bar.fold {
            let start = flat ? fold.minX : fold.minY, end = flat ? fold.maxX : fold.maxY
            let across = flat ? fold.height > fold.width : fold.width > fold.height
            if across {
                let after = flat ? anchor.x >= fold.midX : anchor.y >= fold.midY
                if after, high - end >= half * 2 {
                    low = end + 6
                } else if !after, start - low >= half * 2 {
                    high = start - 6
                }
            }
        }
        let along = min(max(flat ? anchor.x : anchor.y, low + half), max(low + half, high - half))
        panel =
            flat
            ? DropFrame(along, anchor.y + outward.dy * distance, half * 2, 56, corner: 28)
            : DropFrame(anchor.x + outward.dx * distance, along, 56, half * 2, corner: 28)
        let center = panel.center
        let spacing = step
        slots = (0..<count).map { index in
            let shift = (CGFloat(index) - CGFloat(count - 1) / 2) * spacing
            return flat ? CGPoint(x: center.x + shift, y: center.y) : CGPoint(x: center.x, y: center.y + shift)
        }
    }

    /// The side of an item that points the way it pops.
    var outwardEdge: Alignment { outward.dy != 0 ? .top : outward.dx < 0 ? .leading : .trailing }

    /// How far a finger is from the button, the way the items pop.
    func travel(to point: CGPoint) -> CGFloat { (point.x - anchor.x) * outward.dx + (point.y - anchor.y) * outward.dy }

    /// The finger reached the strip.
    func isOut(_ point: CGPoint) -> Bool { travel(to: point) > 58 }

    /// The finger dragged an item on, far enough for what stands behind it.
    func isFurther(_ point: CGPoint, already: Bool) -> Bool {
        travel(to: point) > Feel.furtherStart - (already ? Feel.furtherSlack : 0)
    }

    /// The finger went against the pop far enough to cancel. `start` is where it came down on this button.
    func isPulledBack(_ point: CGPoint, start: CGPoint?, wentOut: Bool, isBack: Bool) -> Bool {
        // The far strip stands at the edge of the window, so there is less room behind it.
        let line = isFar ? 86 - Feel.backLine : wentOut ? Feel.backLine : min(start.map(travel) ?? 0, 0) - Feel.pullBack
        return travel(to: point) < line + (isBack ? Feel.backSlack : 0)
    }

    /// The item for a finger, wherever it is over the strip.
    ///
    /// The current item holds on a little, so it doesn't flicker.
    func item(at point: CGPoint, current: Int?) -> Int? {
        let out = travel(to: point)
        guard out > -50, out < reach else { return nil }
        var best: Int?, distance = Self.near
        for (index, slot) in slots.enumerated() {
            var gap = abs(outward.dy != 0 ? point.x - slot.x : point.y - slot.y)
            if index == current { gap -= 5 }
            if gap < distance { distance = gap; best = index }
        }
        return best
    }

    /// The place of the selected item: out of the strip and above the finger, like a keyboard key.
    func key(for index: Int, width: CGFloat, isFurther: Bool = false) -> DropFrame {
        let slot = slots[index], height: CGFloat = 62
        let lift = 28 + (outward.dx != 0 ? width : height) / 2 + 1 + (isFurther ? Feel.furtherLift : 0)
        let x = min(max(slot.x + outward.dx * lift, sides.lowerBound + width / 2 + 8), sides.upperBound - width / 2 - 8)
        return DropFrame(x, max(slot.y + outward.dy * lift, height / 2 + 8), width, height, corner: 26)
    }
}

/// One action in a strip.
struct StripItem: Identifiable, Equatable {
    /// Everything a strip can do.
    enum Action: Hashable {
        case reload, share, copy, visit, newTab, privateTab, more, close, closeAll, space(UUID), tab(UUID)
    }

    /// What it does.
    let action: Action
    /// Its name.
    let title: String
    /// Its picture, by its system name.
    let symbol: String
    /// The tab whose picture stands in the strip.
    var tab: TouchTab?
    /// The first letter of a space, on its color.
    var letter: String?
    /// Its color, when it has one.
    var color: Color?
    /// Whether dragging it on turns Close tab into Close all tabs.
    var closesAll = false

    /// The action itself.
    var id: Action { action }
    /// A blank page in the window’s private session.
    static let privateTab = StripItem(
        action: .privateTab, title: String(localized: "New private tab"), symbol: "theatermasks.fill")

    /// Whether a longer drag reveals another action.
    var hasFurtherAction: Bool { action == .newTab || closesAll }

    /// What stands behind it, for a finger that drags on.
    var further: StripItem? {
        if action == .newTab { return .privateTab }
        guard closesAll else { return nil }
        return StripItem(action: .closeAll, title: String(localized: "Close all tabs"), symbol: "xmark.square")
    }
    /// Whether it closes something.
    var isDestructive: Bool { action == .close || action == .closeAll }

    /// Compares what is drawn.
    static func == (old: Self, new: Self) -> Bool {
        old.action == new.action && old.title == new.title && old.symbol == new.symbol && old.tab === new.tab
            && old.closesAll == new.closesAll
    }
}
