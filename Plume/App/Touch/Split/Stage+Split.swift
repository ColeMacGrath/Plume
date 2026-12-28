import SwiftUI

/// Two pages at once. A tab dragged out of the strip lands on the half under the finger.
extension Stage {
    /// A tab on its way to one half of the window.
    struct Carry {
        /// The tab.
        let tab: TouchTab
        /// Nil when a menu asked for it.
        ///
        /// Then only the page makes room.
        var point: CGPoint?
        /// The half it would land on, or nil before it reaches the page.
        var side: PaneSide?
        /// The button whose strip it came out of, or nil for the sidebar and menus.
        var control: BarControl?
    }

    /// A page that is going away, still drawn where it was.
    struct Leaving {
        /// The tab.
        let tab: TouchTab
        /// Where it stood.
        let rect: CGRect
    }

    // MARK: Places

    /// The two halves of the page area.
    func panes(share: CGFloat = 0.5) -> PaneGeometry {
        PaneGeometry(size: pageArea.size, fold: window.fold, share: share, gap: hidesGap ? 0 : PaneGeometry.gap)
    }

    /// The place of a tab's page inside the page area.
    func pane(of tab: TouchTab) -> CGRect {
        if let leaving, leaving.tab === tab { return leaving.rect }
        if let split = browser.split(of: tab), let side = split.side(of: tab) { return panes(share: split.share)[side] }
        // The page makes room for the tab that is coming, or takes its own half when it is the one that moves. A start
        // page stays as it is, so the pinned sites keep still under the finger.
        if let carry, let side = carry.side, browser.pair == nil, tab === browser.tab, !tab.isBlank {
            return panes()[carry.tab === tab ? side : side.other]
        }
        return CGRect(origin: .zero, size: pageArea.size)
    }

    /// The window as one half sees it: only the edges it touches have safe areas and buttons.
    func paneWindow(of tab: TouchTab) -> BarGeometry {
        var window = pageWindow
        let rect = pane(of: tab), size = window.size
        window.size = rect.size
        // Each half of a split already stands on one side of the fold.
        if rect.size != size { window.fold = nil }
        window.hasBar = !isMac && rect.maxY > size.height - 1
        if rect.minY > 1 { window.insets.top = 0 }
        if rect.maxY < size.height - 1 { window.insets.bottom = 0 }
        if rect.minX > 1 {
            // The window controls lie over the other half.
            window.insets.top = min(window.insets.top, self.window.insets.top)
            window.insets.leading = 0
            if window.rail == .leading { window.rail = nil }
        }
        if rect.maxX < size.width - 1 {
            window.insets.trailing = 0
            if window.rail == .trailing { window.rail = nil }
        }
        return window
    }

    /// The tab whose page is at a point.
    func tab(at point: CGPoint) -> TouchTab {
        guard let pair = browser.pair else { return browser.tab }
        return pair[panes(share: pair.share).side(at: CGPoint(x: point.x - pageArea.minX, y: point.y - pageArea.minY))]
    }

    /// Touching a page makes it the one the bar talks about.
    func focus(_ tab: TouchTab) {
        guard tab !== browser.tab, browser.pair?.contains(tab) == true, place == .full, slide == 0 else { return }
        ticks += 1
        browser.select(tab)
    }

    // MARK: Drag a tab out of the strip

    /// How far a finger is from the button of a strip, the way its items pop.
    private func travel(from control: BarControl, to point: CGPoint) -> CGFloat {
        let isFar = control == .main && geometry.opensFar
        return StripGeometry(count: 1, control: control, bar: geometry, isFar: isFar).travel(to: point)
    }

    /// The tab that comes out of a strip: the popped one, or the page itself from the strip of its address.
    ///
    /// New tab and Close tab reserve the longer drag for their own actions.
    private var liftable: TouchTab? {
        guard let hover, let strip, strip.items.indices.contains(hover) else { return nil }
        let tab: TouchTab
        switch strip.items[hover].action {
        case .tab(let id):
            guard let found = browser.list.first(where: { $0.id == id }) else { return nil }
            tab = found
        case .newTab, .privateTab, .close, .closeAll: return nil
        default:
            guard strip.control == .main else { return nil }
            tab = browser.tab
        }
        // The page itself takes one half only while it is alone.
        if tab === browser.tab { return browser.pair == nil && browser.canSplit(tab) ? tab : nil }
        return browser.canJoin(tab) && browser.canShare(browser.tab) && browser.pair?.contains(tab) != true ? tab : nil
    }

    /// Lifts the page or the popped tab once the finger leaves the strip behind.
    func startCarry() -> Bool {
        guard let touch, let control = strip?.control, travel(from: control, to: touch.last) > Feel.carryStart,
            let tab = liftable
        else { return false }
        thuds += 1
        finishReveal()
        self.touch?.mode = .carry
        closeStrip()
        animate(Feel.page) {
            carry = Carry(tab: tab, point: touch.last, side: side(at: touch.last), control: control)
        }
        return true
    }

    /// Finds the half under the finger.
    func moveCarry() {
        guard let touch, let control = carry?.control else { return }
        if travel(from: control, to: touch.last) < Feel.carryStart - 30 { return stopCarry(control) }
        moveCarry(to: touch.last, over: side(at: touch.last))
    }

    private func moveCarry(to point: CGPoint, over half: PaneSide?) {
        guard var carry else { return }
        let side = half.flatMap { landing(carry.tab, on: $0) }
        carry.point = point
        if side != carry.side {
            carry.side = side
            ticks += 1
            animate(Feel.page) { self.carry = carry }
        } else {
            animate(Feel.follow) { self.carry = carry }
        }
    }

    /// Back at the bar: the strip comes out again and the same touch goes on.
    private func stopCarry(_ control: BarControl) {
        animate(Feel.page) { carry = nil }
        touch?.mode = .menu
        if strip != nil { animate(Feel.drop) { isStripOpen = true } } else { openStrip(control, sticky: false) }
        updateHover()
    }

    /// Opens the tab in the half under the finger.
    func endCarry() {
        guard let carry, let point = carry.point else { return }
        guard let side = carry.side else { return animate(Feel.drop) { self.carry = nil } }
        put(carry.tab, on: side, from: carryFrame(point).center)
    }

    /// Follows a tab that a finger pulls out of the sidebar.
    ///
    /// - Parameters:
    ///   - tab: A pinned site, open or not, or any other tab.
    ///   - point: Where the finger is.
    func sidebarCarried(_ tab: TouchTab, to point: CGPoint) {
        if carry == nil {
            guard card == nil, !isGridShown, browser.canJoin(tab), browser.canShare(browser.tab) else { return }
            finishReveal()
            thuds += 1
            carry = Carry(tab: tab, point: point)
        }
        guard carry?.tab === tab else { return }
        moveCarry(to: point, over: pageArea.contains(point) ? side(at: point) : nil)
    }

    /// The finger let go of a tab from the sidebar.
    ///
    /// - Parameter cancelled: Whether the system took the touch.
    func sidebarDropped(cancelled: Bool) {
        lifted = nil
        if cancelled { animate(Feel.drop) { carry = nil } } else { endCarry() }
    }

    // MARK: Drag a pinned site from the shelf

    /// The halves that a pinned site can reach without crossing the shelf it comes from.
    private var openSides: [PaneSide] {
        let area = pageArea, plate = restLayout.plate, depth = area.height * Feel.splitEdge
        // Side by side, the whole height of the page is free on both sides.
        guard panes().isStacked else { return [.first, .second] }
        return (plate.minY > area.minY + depth ? [.first] : []) + (plate.maxY < area.maxY - depth ? [.second] : [])
    }

    /// The half that a pinned site from the shelf would take.
    ///
    /// In the middle of the page letting go removes the site, so a split begins at the edges.
    ///
    /// - Parameters:
    ///   - point: Where the finger is.
    ///   - current: The half it would take now. Leaving it needs a longer way back.
    /// - Returns: Nil away from the edges.
    func shelfSide(at point: CGPoint, current: PaneSide?) -> PaneSide? {
        guard browser.canShare(browser.tab) else { return nil }
        let area = pageArea
        let part =
            panes().isStacked ? (point.y - area.minY) / max(area.height, 1) : (point.x - area.minX) / max(area.width, 1)
        func edge(_ side: PaneSide) -> CGFloat { Feel.splitEdge + (current == side ? Feel.splitSlack : 0) }
        let side: PaneSide? = part < edge(.first) ? .first : part > 1 - edge(.second) ? .second : nil
        return side.flatMap { openSides.contains($0) ? $0 : nil }
    }

    /// What the guides show: the halves in reach, and the one that letting go would fill.
    var splitGuide: (sides: [PaneSide], chosen: PaneSide?)? {
        if let carry { return carry.point == nil ? nil : ([.first, .second], carry.side) }
        guard let held = shelf.held, browser.canShare(browser.tab) else { return nil }
        switch held.mode {
        case .splitting(let side): return (openSides, side)
        case .lifted, .removing, .moving: return (openSides, nil)
        case .popped, .back: return nil
        }
    }

    /// The word for one half, as the device shows it now.
    func name(of side: PaneSide) -> String {
        switch (panes().isStacked, side) {
        case (true, .first): String(localized: "Top")
        case (true, .second): String(localized: "Bottom")
        case (false, .first): String(localized: "Left")
        case (false, .second): String(localized: "Right")
        }
    }

    /// The half that a tab would take.
    ///
    /// A pinned site already on screen opens a second time, on the half that waits or in place of the other page.
    private func landing(_ tab: TouchTab, on side: PaneSide) -> PaneSide? {
        guard let pair = browser.pair, let own = pair.side(of: tab) else { return side }
        return browser.waitingSide ?? (side == own ? nil : side)
    }

    private func side(at point: CGPoint) -> PaneSide {
        panes(share: browser.pair?.share ?? 0.5).side(
            at: CGPoint(x: point.x - pageArea.minX, y: point.y - pageArea.minY))
    }

    /// The carried tab floats above the finger, so it can be seen.
    func carryFrame(_ point: CGPoint) -> DropFrame {
        let side: CGFloat = 88, size = window.size
        return DropFrame(
            min(max(point.x, side / 2 + 8), size.width - side / 2 - 8),
            max(point.y - 50, window.insets.top + side / 2 + 8), side, side, corner: 26)
    }

    // MARK: Begin and end

    /// The new page opens as a circle inside its half.
    ///
    /// Beside a start page, the next chosen site takes the other half.
    func put(_ tab: TouchTab, on side: PaneSide, from point: CGPoint) {
        if tab === browser.tab, browser.pair == nil {
            // The page on screen makes room for a start page.
            thuds += 1
            return animate(Feel.page) {
                browser.halve(on: side); carry = nil
            }
        }
        guard browser.canJoin(tab), let side = landing(tab, on: side) else {
            return animate(Feel.drop) { carry = nil }
        }
        let tab = browser.joining(tab)
        let stays = browser.pair?[side.other] ?? browser.tab, goes = browser.pair?[side]
        arrive(tab, from: point, over: goes) { browser.pair(tab, on: side, with: stays) }
    }

    private func arrive(_ tab: TouchTab, from point: CGPoint, over old: TouchTab? = nil, _ change: () -> Void) {
        finishReveal()
        leaving = old.map { Leaving(tab: $0, rect: pane(of: $0)) }
        reveal = Reveal(old: .pane(tab), center: point)
        revealRadius = 24
        change()
        carry = nil
        thuds += 1
        guard !reduceMotion else { return finishReveal() }
        grow(after: nil)
    }

    /// Opens a tab beside the current one, from a menu.
    func split(with tab: TouchTab) {
        guard tab !== browser.tab, browser.pair?.contains(tab) != true, browser.canJoin(tab),
            browser.canShare(browser.tab)
        else { return }
        if let side = browser.waitingSide ?? (browser.pair == nil && browser.tab.isBlank ? .first : nil) {
            put(tab, on: side, from: middle(of: panes(share: browser.pair?.share ?? 0.5)[side]))
        } else if let pair = browser.pair, let side = pair.side(of: browser.tab)?.other {
            put(tab, on: side, from: middle(of: panes(share: pair.share)[side]))
        } else {
            makeRoom(for: tab, on: .second) { [self] in put(tab, on: .second, from: middle(of: panes().second)) }
        }
    }

    /// The tab that a menu puts beside the current one: the last one, or any other with a website.
    var neighborForSplit: TouchTab? {
        guard browser.canSplit(browser.tab) else { return nil }
        if let last = browser.last, browser.canJoin(last) { return last }
        return browser.list.first { $0 !== browser.tab && browser.canJoin($0) }
    }

    private func makeRoom(for tab: TouchTab, on side: PaneSide, _ done: @escaping () -> Void) {
        finishReveal()
        animate(Feel.page) {
            carry = Carry(tab: tab, side: side)
        } done: { [self] in
            if let carry, carry.tab === tab, carry.point == nil { done() }
        }
    }

    private func middle(of rect: CGRect) -> CGPoint {
        CGPoint(x: pageArea.minX + rect.midX, y: pageArea.minY + rect.midY)
    }

    /// One page takes the whole window.
    ///
    /// The other one stays a tab.
    func endSplit(keeping tab: TouchTab) {
        guard let other = browser.pair?.partner(of: tab) else { return }
        thuds += 1
        browser.select(tab)
        grow(over: other) { browser.unpair() }
    }

    /// Leaves the split and keeps the page in use.
    ///
    /// A half that still waits for a site has nothing to keep, so the website beside it stays and the empty tab goes.
    func leaveSplit() {
        guard let pair = browser.pair else { return }
        endSplit(keeping: browser.waitingSide.map { pair[$0.other] } ?? browser.tab)
    }

    /// Whether More can put something beside the page.
    var canSplitPage: Bool { browser.canSplit(browser.tab) }

    /// Puts the last site beside the page, or leaves the other half for the next one chosen.
    func splitPage() {
        if let other = neighborForSplit { return split(with: other) }
        guard canSplitPage else { return }
        put(browser.tab, on: .first, from: middle(of: panes().first))
    }

    /// The page that stays grows over the one that goes.
    func grow(over tab: TouchTab, _ change: () -> Void) {
        finishReveal()
        leaving = Leaving(tab: tab, rect: pane(of: tab))
        animate(Feel.page, change) { [self] in
            if leaving?.tab === tab { leaving = nil }
        }
    }

    /// Brings back the half that was just closed.
    func reopenSplit() -> Bool {
        guard let closed = browser.closed, let partner = closed.partner, browser.pair == nil,
            partner.tab === browser.tab, !isGridShown
        else { return false }
        makeRoom(for: closed.tab, on: partner.side) { [self] in
            arrive(closed.tab, from: middle(of: panes()[partner.side])) { browser.reopen() }
        }
        return true
    }

    // MARK: The divider

    /// Changes the size of both pages.
    func dividerMoved(by travel: CGSize) {
        guard let split = browser.pair else { return }
        let start = dividerStart ?? split.share, wanted = start + panes(share: start).part(of: travel)
        dividerStart = start
        browser.share = min(max(wanted, PaneGeometry.least), 1 - PaneGeometry.least)
        let closing: PaneSide? =
            wanted < PaneGeometry.closes ? .first : wanted > 1 - PaneGeometry.closes ? .second : nil
        guard closing != closingPane else { return }
        thuds += 1
        animate(Feel.key) { closingPane = closing }
    }

    /// Keeps the new sizes, or closes a page that became too small.
    func dividerReleased(cancelled: Bool) {
        guard dividerStart != nil else { return }
        dividerStart = nil
        let closing = closingPane
        animate(Feel.key) { closingPane = nil }
        if let closing, !cancelled, let pair = browser.pair { endSplit(keeping: pair[closing.other]) }
    }
}
