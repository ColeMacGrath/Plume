import SwiftUI

/// The finger on the pinned sites of a start page.
@Observable final class TouchShelf {
    /// What letting go would do.
    enum Mode: Equatable {
        /// On the shelf: the site under the finger pops out, like in the strip.
        case popped
        /// Held first, then moved: the site follows the finger and the others make room.
        case moving
        /// Off the shelf, but close. Letting go puts it back.
        case lifted
        /// Far enough. Letting go removes it.
        case removing
        /// At an edge of the page. Letting go opens it on that half.
        case splitting(PaneSide)
        /// Pulled down, against the pop. The site is back in its place and letting go does nothing.
        case back
    }

    /// The site under the finger.
    struct Held {
        /// The site.
        var pin: UUID
        /// Its new place among the others, while it moves.
        var slot: Int?
        /// Where the finger came down.
        let start: CGPoint
        /// Where the finger is.
        var point: CGPoint
        /// What letting go would do.
        var mode = Mode.popped
        /// Whether the finger moved since it came down.
        var hasMoved = false
        /// Held still long enough.
        ///
        /// Letting go edits it.
        var isEditing = false
        /// Was about to be edited when it was pulled down.
        ///
        /// The way back up returns to that.
        var wasEditing = false
        /// Below this line the site stays in its place.
        var backLine: CGFloat = 0
    }

    /// The site that was held and is still going back into its place.
    var held: Held?
    /// A site that was just removed.
    var farewell: ShelfFarewell?
    /// Where the shelf in use is, in points of the stage.
    ///
    /// Two start pages can be on screen.
    var place = Place()
    /// The page of sites on screen, counted from zero.
    ///
    /// More than one exists only when they don’t all fit.
    var page = 0
    /// Whether the last change of page went forward.
    var turnsForward = true
    /// Waits for the end of the hold.
    @ObservationIgnored var holding: Task<Void, Never>?
    /// Waits while a moved site rests at the side of the shelf.
    @ObservationIgnored var turning: Task<Void, Never>?

    /// A piece of a start page with room for the sites.
    struct Place: Equatable {
        /// Its place on the stage.
        var frame = CGRect.zero
        /// The sizes of its sites.
        var metrics = ShelfMetrics.touch
        /// The most lines that fit.
        var rows = 1
        /// Whether the glass is as wide as its room, in line with an address of the same width.
        var fills = false
    }

    /// The shelf now.
    ///
    /// The gap of a site about to be removed is already closed, and a moving one has its new place.
    ///
    /// - Parameters:
    ///   - pins: The pinned sites in their saved order.
    ///   - place: Where the shelf is.
    ///   - held: The site under the finger.
    ///   - page: The page on screen.
    /// - Returns: Where each site stands.
    static func layout(_ pins: [UUID], at place: Place, held: Held?, page: Int = 0) -> TouchShelfLayout {
        var order = pins
        if let held, held.mode == .removing || held.mode == .moving {
            order.removeAll { $0 == held.pin }
            if held.mode == .moving, let slot = held.slot { order.insert(held.pin, at: min(slot, order.count)) }
        }
        return TouchShelfLayout(
            pins: order, count: pins.count, frame: place.frame, metrics: place.metrics, most: place.rows,
            fills: place.fills, page: page)
    }
}

/// The sizes of a shelf.
nonisolated struct ShelfMetrics: Equatable {
    /// The width of a site’s picture.
    let side: CGFloat
    /// From one site to the next.
    let step: CGFloat
    /// From one line to the next.
    let row: CGFloat
    /// The room a name takes under its site.
    let name: CGFloat

    /// The sizes of the touch style.
    static let touch = ShelfMetrics(side: 60, step: 84, row: 98, name: 20)
    /// The sizes in a low window, such as an iPhone on its side, where one line has to be enough.
    static let low = ShelfMetrics(side: 54, step: 68, row: 92, name: 20)
}

/// Where the sites stand on their glass plate: one line where it fits, or as few even lines as possible.
///
/// When they need more lines than there is room for, they stand on pages of the same size.
nonisolated struct TouchShelfLayout {
    /// The room for the dots below the glass when there is more than one page.
    static let dots: CGFloat = 44

    /// The sites on this page, in order.
    let pins: [UUID]
    /// How many sites come before this page.
    let before: Int
    /// This page, counted from zero.
    let page: Int
    /// How many pages there are.
    let pages: Int
    /// The glass behind the sites.
    let plate: CGRect
    private let metrics: ShelfMetrics
    private let columns: Int
    /// From one site to the next on this glass.
    private let step: CGFloat

    /// Lines for a number of sites.
    static func lines(count: Int, width: CGFloat, metrics: ShelfMetrics) -> Int {
        let most = max(1, Int(width / metrics.step))
        return max(1, (count + most - 1) / most)
    }

    /// Finds the lines that fit, with room for the dots when one page isn’t enough.
    ///
    /// - Parameters:
    ///   - count: The number of sites.
    ///   - room: The room for the glass and the dots.
    ///   - metrics: The sizes of the sites.
    /// - Returns: The lines of a page, and the height of the dots or zero.
    static func rows(count: Int, in room: CGSize, metrics: ShelfMetrics) -> (rows: Int, dots: CGFloat) {
        let need = lines(count: count, width: room.width, metrics: metrics)
        if need <= max(1, Int(room.height / metrics.row)) { return (need, 0) }
        return (max(1, Int((room.height - dots) / metrics.row)), dots)
    }

    /// Places the sites of one page.
    ///
    /// - Parameters:
    ///   - pins: Every site, in order.
    ///   - count: The number of saved sites, when one of them is off the shelf. Its page stays until the finger lets go.
    ///   - frame: The room for the glass.
    ///   - metrics: The sizes of the sites.
    ///   - most: The most lines that fit.
    ///   - fills: Whether the glass takes the whole width of its room.
    ///   - wanted: The page, which stays inside the ones there are.
    init(
        pins: [UUID], count: Int? = nil, frame: CGRect, metrics: ShelfMetrics, most: Int, fills: Bool = false,
        page wanted: Int = 0
    ) {
        self.metrics = metrics
        let saved = max(pins.count, count ?? 0),
            // On a single page the others close the gap at once, as they always did.
            all = Self.lines(count: saved, width: frame.width, metrics: metrics) > max(1, most) ? saved : pins.count,
            rows = min(max(1, most), Self.lines(count: all, width: frame.width, metrics: metrics)),
            fit = max(1, Int(frame.width / metrics.step))
        columns = max(1, min(fit, (all + rows - 1) / rows))
        // A full line spreads over the glass. A shorter one stays together in the middle.
        step = fills && columns == fit ? frame.width / CGFloat(columns) : metrics.step
        let whole = columns * rows
        pages = max(1, (all + whole - 1) / whole)
        page = min(max(0, wanted), pages - 1)
        before = page * whole
        self.pins = Array(pins.dropFirst(before).prefix(whole))
        // Every page has the same glass, so it doesn’t jump on the last one.
        let used = pages > 1 ? rows : max(1, (self.pins.count + columns - 1) / columns),
            size = CGSize(
                width: fills ? frame.width : CGFloat(columns) * step, height: CGFloat(used) * metrics.row)
        plate = CGRect(
            x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The middle of a site's picture.
    func center(of pin: UUID) -> CGPoint? {
        guard let index = pins.firstIndex(of: pin) else { return nil }
        let row = index / columns, inRow = min(columns, pins.count - row * columns),
            start = plate.midX - CGFloat(inRow) * step / 2
        return CGPoint(
            x: start + (CGFloat(index % columns) + 0.5) * step,
            y: plate.minY + (CGFloat(row) + 0.5) * metrics.row - metrics.name / 2)
    }

    /// The site nearest to a finger.
    ///
    /// The current one holds on a little, so it doesn't flicker.
    func pin(at point: CGPoint, current: UUID?) -> UUID? {
        func gap(_ pin: UUID) -> CGFloat {
            guard let center = center(of: pin) else { return .infinity }
            return hypot(center.x - point.x, center.y + metrics.name / 2 - point.y) - (pin == current ? 10 : 0)
        }
        return pins.min { gap($0) < gap($1) }
    }

    /// How far a point is from the plate.
    func distance(to point: CGPoint) -> CGFloat {
        hypot(max(plate.minX - point.x, 0, point.x - plate.maxX), max(plate.minY - point.y, 0, point.y - plate.maxY))
    }
}
