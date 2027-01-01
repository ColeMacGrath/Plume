import SwiftUI
import Testing
@testable import Plume

/// Checks where the bar, its strips, both halves of a split and the cards stand on every window size.
struct TouchGeometryTests {
    /// One window, with the safe areas that its device has.
    nonisolated struct Window: CustomTestStringConvertible {
        let testDescription: String
        let bar: BarGeometry

        init(
            _ name: String, _ width: CGFloat, _ height: CGFloat, insets: EdgeInsets = EdgeInsets(),
            rail: HorizontalEdge? = nil, fold: CGRect? = nil
        ) {
            testDescription = name
            bar = BarGeometry(size: CGSize(width: width, height: height), insets: insets, rail: rail, fold: fold)
        }
    }

    private nonisolated static let phone = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
    nonisolated static let windows = [
        Window("small iPhone", 375, 667, insets: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0)),
        Window("iPhone", 402, 874, insets: phone),
        Window("iPhone sideways", 874, 402, insets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
        Window("Duo closed", 560, 400, rail: .trailing),
        Window("Duo closed, left", 560, 400, rail: .leading),
        Window("Duo open", 960, 700, rail: .trailing),
        Window("Duo half folded", 960, 700, rail: .trailing, fold: CGRect(x: 470, y: 0, width: 20, height: 700)),
        Window("Duo upright", 640, 900, insets: phone),
        Window("Duo upright, folded", 640, 900, insets: phone, fold: CGRect(x: 0, y: 440, width: 640, height: 20)),
        Window("iPad window, 320", 320, 700, insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
        Window("iPad window, 560", 560, 800, insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
        Window("iPad window, 744", 744, 1133, insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
        Window("iPad", 1180, 820, insets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)),
    ]

    private func rect(_ frame: DropFrame) -> CGRect {
        CGRect(
            x: frame.center.x - frame.size.width / 2, y: frame.center.y - frame.size.height / 2,
            width: frame.size.width, height: frame.size.height)
    }

    @Test(arguments: windows, [(false, false), (true, false), (true, true)])
    func `Every button is inside the window, big enough and apart from the others`(
        window: Window, pages: (back: Bool, forward: Bool)
    ) {
        var bar = window.bar
        bar.hasBack = pages.back
        bar.hasForward = pages.forward
        for wish: CGFloat in [40, 180, 900] {
            bar.wish = wish
            var controls: [BarControl] = [.spaces, .main, .tabs]
            if pages.back { controls.append(.back) }
            if pages.forward { controls.append(.forward) }
            let places = controls.map { rect(bar.rest($0)) }
            let whole = CGRect(origin: .zero, size: bar.size)
            for (index, place) in places.enumerated() {
                #expect(whole.contains(place), "\(controls[index]) leaves the window")
                #expect(place.width >= 44 && place.height >= 44, "\(controls[index]) is too small for a finger")
                for other in places[(index + 1)...] { #expect(!place.intersects(other)) }
                if let fold = bar.fold, fold.height > fold.width { #expect(!place.intersects(fold)) }
            }
        }
    }

    /// Seven items on the smallest iPhone, the most that one strip ever holds.
    @Test(arguments: windows, [BarControl.main, .spaces, .tabs])
    func `Each of seven items can be chosen`(window: Window, control: BarControl) {
        for count in 1...7 {
            let strip = StripGeometry(count: count, control: control, bar: window.bar, isFar: false)
            #expect(strip.slots.count == count)
            for (index, slot) in strip.slots.enumerated() {
                #expect(strip.item(at: slot, current: nil) == index)
                // The item under the finger stays chosen when the finger rests between two.
                #expect(strip.item(at: slot, current: index) == index)
                let key = rect(strip.key(for: index, width: 168))
                #expect(key.minX >= 0 && key.maxX <= window.bar.size.width && key.minY >= 0)
            }
        }
    }

    @Test func `Seven items take no more room than six`() {
        let bar = Self.windows[0].bar
        let six = StripGeometry(count: 6, control: .main, bar: bar),
            seven = StripGeometry(
                count: 7, control: .main, bar: bar)
        #expect(seven.panel.size == six.panel.size)
        #expect(rect(seven.panel).minX >= 0 && rect(seven.panel).maxX <= bar.size.width)
    }

    @Test(arguments: [BarControl.main, .tabs])
    func `Pulling back cancels, and only a long way on reaches what stands behind an item`(control: BarControl) {
        let strip = StripGeometry(count: 5, control: control, bar: Self.windows[1].bar)
        func point(_ travel: CGFloat) -> CGPoint { CGPoint(x: strip.anchor.x, y: strip.anchor.y - travel) }
        #expect(!strip.isOut(point(0)) && strip.isOut(point(86)))
        #expect(strip.isPulledBack(point(10), start: strip.anchor, wentOut: true, isBack: false))
        #expect(!strip.isPulledBack(point(80), start: strip.anchor, wentOut: true, isBack: false))
        #expect(!strip.isPulledBack(point(0), start: strip.anchor, wentOut: false, isBack: false))
        #expect(!strip.isFurther(point(86), already: false))
        #expect(strip.isFurther(point(Feel.furtherStart + 1), already: false))
        // The way back needs more, so an unsteady finger doesn’t switch between Close tab and Close all tabs.
        #expect(strip.isFurther(point(Feel.furtherStart - 10), already: true))
        #expect(!strip.isFurther(point(Feel.furtherStart - 20), already: true))
    }

    @Test(arguments: windows) func `A card stays inside the window, above the keyboard and off the fold`(window: Window)
    {
        for keyboard: CGFloat in [0, 260] {
            let card = rect(window.bar.card(height: 900, keyboard: keyboard))
            #expect(card.minX >= 0 && card.maxX <= window.bar.size.width)
            #expect(card.minY >= window.bar.insets.top)
            #expect(card.maxY <= window.bar.size.height - keyboard)
            if let fold = window.bar.fold { #expect(!card.insetBy(dx: 1, dy: 1).intersects(fold)) }
        }
    }

    @Test(arguments: windows) func `The end of a page can scroll clear of the bar`(window: Window) {
        let main = rect(window.bar.rest(.main))
        #expect(window.bar.scrollRoom >= window.bar.size.height - main.minY)
        var half = window.bar
        half.hasBar = false
        #expect(half.scrollRoom == half.insets.bottom)
    }

    @Test(arguments: windows) func `A page of Plume’s own ends above the bar`(window: Window) {
        let main = rect(window.bar.rest(.main))
        let covered = window.bar.messageInsets
        #expect(window.bar.size.height - covered.bottom <= main.minY)
        #expect(covered.top == window.bar.pageInsets.top)
        #expect(covered.leading == window.bar.pageInsets.leading)
        #expect(covered.trailing == window.bar.pageInsets.trailing)
        var half = window.bar
        half.hasBar = false
        #expect(half.messageInsets == half.pageInsets)
    }

    // MARK: Two pages

    @Test(arguments: [
        (CGSize(width: 402, height: 874), true), (CGSize(width: 559, height: 400), true),
        (CGSize(width: 560, height: 400), false), (CGSize(width: 640, height: 900), true),
        (CGSize(width: 700, height: 900), false), (CGSize(width: 1180, height: 820), false),
        (CGSize(width: 874, height: 402), false),
    ])
    func `Narrow windows put one page above the other`(size: CGSize, isStacked: Bool) {
        let panes = PaneGeometry(size: size, fold: nil)
        #expect(panes.isStacked == isStacked)
        #expect(!panes.first.intersects(panes.second))
        #expect(panes.first.union(panes.second) == CGRect(origin: .zero, size: size))
        #expect(panes.side(at: CGPoint(x: panes.first.midX, y: panes.first.midY)) == .first)
        #expect(panes.side(at: CGPoint(x: panes.second.midX, y: panes.second.midY)) == .second)
    }

    @Test(arguments: [0, 0.1, 0.5, 0.9, 1], [CGFloat(0), PaneGeometry.gap])
    func `Neither page gets too small to use`(share: CGFloat, gap: CGFloat) {
        for size in [CGSize(width: 402, height: 874), CGSize(width: 1180, height: 820)] {
            let panes = PaneGeometry(size: size, fold: nil, share: share, gap: gap)
            for page in [panes.first, panes.second] {
                #expect((panes.isStacked ? page.height : page.width) >= 199)
            }
            let room = panes.isStacked ? panes.divider.height : panes.divider.width
            #expect(abs(room - gap) < 0.01)
        }
    }

    /// The person’s own share doesn’t count there, because half a page would lie on the bend.
    @Test(arguments: [
        (CGSize(width: 960, height: 700), CGRect(x: 470, y: 0, width: 20, height: 700), false),
        (CGSize(width: 640, height: 900), CGRect(x: 0, y: 440, width: 640, height: 20), true),
        (CGSize(width: 960, height: 700), CGRect(x: 480, y: 0, width: 0, height: 700), false),
    ])
    func `A partly folded iPhone Duo divides at its fold`(size: CGSize, fold: CGRect, isStacked: Bool) {
        for share in [0.25, 0.5, 0.75] {
            let panes = PaneGeometry(size: size, fold: fold, share: share)
            #expect(panes.isStacked == isStacked)
            #expect(!panes.first.intersects(panes.second))
            let page = isStacked ? panes.first.maxY : panes.first.maxX, start = isStacked ? fold.minY : fold.minX
            #expect(page <= start)
            #expect((isStacked ? panes.second.minY : panes.second.minX) >= (isStacked ? fold.maxY : fold.maxX))
            #expect((isStacked ? panes.divider.height : panes.divider.width) >= PaneGeometry.gap)
        }
    }

    // MARK: Cards

    @Test(arguments: windows, [1, 2, 5, 41])
    func `Cards never overlap, leave the window or lie on the fold`(window: Window, count: Int) {
        let grid = GridGeometry(count: count, bar: window.bar)
        let cards = (0..<count).map(grid.card)
        for (index, card) in cards.enumerated() {
            #expect(card.minX >= 0 && card.maxX <= window.bar.size.width && card.width > 90)
            #expect(card.maxY <= grid.height)
            if let next = cards.dropFirst(index + 1).first { #expect(!card.intersects(next)) }
            if let fold = window.bar.fold, fold.height > fold.width {
                #expect(card.maxX <= fold.minX || card.minX >= fold.maxX)
            }
        }
    }

    /// Only the cards on screen may be drawn, so a thousand tabs cost no more than twenty.
    @Test(arguments: windows) func `A thousand tabs draw only the cards on screen`(window: Window) {
        let grid = GridGeometry(count: 1000, bar: window.bar)
        for index in [0, 1, 499, 998, 999] {
            let scroll = grid.scroll(showing: index)
            let range = grid.visible(from: grid.row(at: scroll), count: 1000)
            #expect(range.contains(index) && range.count <= 60)
            let seen = CGRect(x: 0, y: scroll, width: window.bar.size.width, height: window.bar.size.height)
            let missing = (0..<1000).filter { grid.card($0).intersects(seen) && !range.contains($0) }
            #expect(missing.isEmpty)
        }
        #expect(grid.visible(from: 5000, count: 1000).isEmpty)
        #expect(grid.visible(from: 0, count: 0).isEmpty)
    }

    // MARK: Compact controls

    /// A long site once made the small address wider than the window, with its end out of sight.
    @Test(arguments: windows) func `The small address stays inside its window`(window: Window) {
        for width in [80, 200, 469, 2000] as [CGFloat] {
            let pill = window.bar.pill(width: width), half = pill.size.width / 2
            #expect(pill.center.x - half >= 0 && pill.center.x + half <= window.bar.size.width)
            #expect(pill.size.width <= width && (width > 200 || pill.size.width == width))
            if let fold = window.bar.fold, fold.height > fold.width {
                #expect(pill.center.x + half <= fold.minX || pill.center.x - half >= fold.maxX)
            }
        }
    }

    @Test func `The divider tells where it really is and moves only where it can`() {
        let wide = PaneGeometry(size: CGSize(width: 1000, height: 700), fold: nil, share: 0.7)
        #expect(abs(wide.share - 0.7) < 0.001 && wide.range == 0.25...0.75)
        // Each half needs 200 points, so a quarter of this window is less than it can have.
        let narrow = PaneGeometry(size: CGSize(width: 390, height: 612), fold: nil, share: 0.25)
        #expect(narrow.share > 0.33 && narrow.range?.lowerBound == narrow.share)
        #expect(PaneGeometry(size: CGSize(width: 390, height: 300), fold: nil, share: 0.25).range == nil)
        let folded = PaneGeometry(
            size: CGSize(width: 960, height: 700), fold: CGRect(x: 470, y: 0, width: 20, height: 700), share: 0.25)
        #expect(folded.share == 0.5 && folded.range == nil)
    }

    // MARK: Pinned sites

    /// Sites right above the address were easy to take for it.
    @Test(arguments: windows) func `Pinned sites stay clear of the address in every window`(window: Window) {
        let bar = window.bar
        for count in [1, 8, 40] {
            let places = StartPlaces(window: bar, count: count)
            let address = bar.size.height - max(bar.insets.bottom, 10) - 52
            #expect(places.shelf.maxY <= address - StartPlaces.clearance)
            #expect(places.header.maxY <= places.shelf.minY || places.header.maxX <= places.shelf.minX)
        }
    }

    /// The glass in a closed iPhone Duo has the same edges as the address below it.
    @Test func `A closed Duo on its side shows eight sites in one line as wide as the address`() throws {
        let bar = BarGeometry(size: CGSize(width: 678, height: 466), rail: .trailing)
        let places = StartPlaces(window: bar, count: 8), pins = (0..<8).map { _ in UUID() }
        let shelf = TouchShelfLayout(
            pins: pins, frame: places.shelf, metrics: places.metrics, most: places.rows, fills: bar.isAddressFull)
        #expect(places.rows == 1 && shelf.pages == 1 && shelf.plate.width == places.shelf.width)
        let centers = try pins.map { try #require(shelf.center(of: $0)) }
        #expect(centers.allSatisfy { shelf.plate.insetBy(dx: places.metrics.side / 2, dy: 0).contains($0) })
        #expect(zip(centers, centers.dropFirst()).allSatisfy { $1.x - $0.x >= places.metrics.step })
    }

    /// Sites past the last line were once missing from the shelf.
    @Test(arguments: [24, 25, 1000]) func `A phone shows every pinned site on some page`(count: Int) {
        let pins = (0..<count).map { _ in UUID() }
        let room = CGSize(width: 362, height: 669), fit = TouchShelfLayout.rows(count: count, in: room, metrics: .touch)
        #expect((fit.dots > 0) == (count > 24))
        #expect(CGFloat(fit.rows) * ShelfMetrics.touch.row + fit.dots <= room.height)
        let frame = CGRect(x: 14, y: 80, width: 362, height: CGFloat(fit.rows) * ShelfMetrics.touch.row)
        let first = TouchShelfLayout(pins: pins, frame: frame, metrics: .touch, most: fit.rows)
        let all = (0..<first.pages).flatMap {
            TouchShelfLayout(pins: pins, frame: frame, metrics: .touch, most: fit.rows, page: $0).pins
        }
        #expect(all == pins && first.pages == (count + 23) / 24)
        // A site lifted off the last page leaves that page on screen, also when it was alone there.
        let place = TouchShelf.Place(frame: frame, metrics: .touch, rows: fit.rows), last = pins[count - 1]
        let held = TouchShelf.Held(pin: last, start: .zero, point: .zero, mode: .removing)
        let lifted = TouchShelf.layout(pins, at: place, held: held, page: first.pages - 1)
        #expect(lifted.page == first.pages - 1 && lifted.pages == first.pages && !lifted.pins.contains(last))
    }

    @Test(
        arguments: [320, 402, 960] as [CGFloat],
        [ShelfMetrics.touch, ShelfMetrics(side: 62, step: 76, row: 76, name: 0)])
    func `Every pinned site has its own place on the shelf`(width: CGFloat, metrics: ShelfMetrics) throws {
        let pins = (0..<9).map { _ in UUID() }
        let frame = CGRect(x: 0, y: 200, width: width, height: 400)
        let shelf = TouchShelfLayout(pins: pins, frame: frame, metrics: metrics, most: 4)
        #expect(shelf.pins == pins)
        #expect(frame.minX <= shelf.plate.minX && shelf.plate.maxX <= frame.maxX)
        for pin in pins {
            let center = try #require(shelf.center(of: pin))
            #expect(shelf.plate.contains(center) && shelf.pin(at: center, current: nil) == pin)
        }
        #expect(shelf.center(of: UUID()) == nil)
        #expect(shelf.distance(to: CGPoint(x: shelf.plate.midX, y: shelf.plate.midY)) == 0)
        #expect(shelf.distance(to: CGPoint(x: shelf.plate.midX, y: shelf.plate.maxY + 30)) == 30)
        let crowded = TouchShelfLayout(pins: pins, frame: frame, metrics: metrics, most: 1)
        #expect(crowded.pins == Array(pins.prefix(Int(width / metrics.step))) && crowded.page == 0)
        // The other pages have the rest, each site once, on glass of the same size.
        let pages = (0..<crowded.pages).map {
            TouchShelfLayout(pins: pins, frame: frame, metrics: metrics, most: 1, page: $0)
        }
        #expect(pages.flatMap(\.pins) == pins && pages.allSatisfy { $0.plate == crowded.plate })
        #expect(pages.allSatisfy { page in page.pins.allSatisfy { page.center(of: $0) != nil } })
        #expect(TouchShelfLayout(pins: pins, frame: frame, metrics: metrics, most: 1, page: 99).page == pages.count - 1)
        #expect(TouchShelfLayout(pins: [], frame: frame, metrics: metrics, most: 2).pin(at: .zero, current: nil) == nil)
    }
}
