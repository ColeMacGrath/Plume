import SwiftUI

/// All tabs. The page shrinks into its card, under the finger or by itself.
extension Stage {
    /// Where the cards stand.
    ///
    /// - Parameter count: The number of cards.
    /// - Returns: Their places.
    func gridGeometry(count: Int) -> GridGeometry {
        var bar = window
        // The name of the space stays clear of the window buttons.
        bar.insets.top = max(bar.insets.top, windowControls.height)
        return GridGeometry(count: count, bar: bar)
    }

    /// Where the current page is drawn.
    var pageRect: CGRect {
        switch place {
        case .full: pane(of: browser.tab)
        case .held: held
        case .card: cardRect.offsetBy(dx: 0, dy: -gridScroll)
        }
    }

    /// The card of the page on screen.
    private func index(in cards: [CardGroup]) -> Int { cards.firstIndex { $0.contains(browser.tab) } ?? 0 }

    /// Where the page on screen stands on its card, before scrolling.
    private var cardRect: CGRect {
        let cards = browser.cards
        let card = gridGeometry(count: cards.count).card(index(in: cards))
        guard let side = browser.pair?.side(of: browser.tab) else { return card }
        return cardPanes(card.size)[side].offsetBy(dx: card.minX, dy: card.minY)
    }

    /// What a card says about a tab.
    ///
    /// A private one shows only its position, like the overview on the Mac.
    func cardTitle(_ tab: TouchTab) -> String {
        guard browser.space.isPrivate else { return tab.title }
        return String(localized: "Private tab \((browser.list.firstIndex { $0 === tab } ?? 0) + 1)")
    }

    /// The two halves of a card, placed like the pages in the window.
    func cardPanes(_ size: CGSize) -> PaneGeometry {
        PaneGeometry(size: size, isStacked: panes().isStacked, gap: CardGroup.gap)
    }

    /// Closes one tab while its card still accepts input.
    ///
    /// - Parameter tab: The tab under the swipe or close button. A lift, lock or change of space cancels the action.
    func closeFromGrid(_ tab: TouchTab) {
        guard isGridOpen, card == nil, acceptsCommands, tab.model === browser.tabs,
            let record = tab.record, record.state != .closed
        else { return }
        closeTab(tab, from: .zero)
    }

    // MARK: Two tabs on one card

    /// Whether a carried tab can open beside the tab of a card.
    ///
    /// - Parameters:
    ///   - id: The carried tab.
    ///   - card: The card under the finger.
    /// - Returns: False for the same card and for one that already holds two tabs.
    func canJoin(_ id: UUID, on card: CardGroup) -> Bool {
        guard !card.isSplit, card.id != id, let tab = browser.list.first(where: { $0.id == id }) else { return false }
        return browser.canSplit(tab) && browser.split(of: tab) == nil && browser.canShare(card.first)
    }

    /// Opens a carried tab beside the tab of a card.
    ///
    /// - Parameters:
    ///   - id: The carried tab.
    ///   - card: The card where it was let go.
    ///   - point: Where the pages open.
    func join(_ id: UUID, on card: CardGroup, from point: CGPoint) {
        guard canJoin(id, on: card) else { return }
        thuds += 1
        change(from: point) { browser.pair(browser.handle(id), on: .second, with: card.first) }
    }

    /// Separates the two tabs of a card and stays in all tabs.
    ///
    /// - Parameter card: A card with two tabs.
    func separate(_ card: CardGroup) {
        thuds += 1
        animate(Feel.page) { browser.ungroup(card.first) }
    }

    /// Shows the cards of all tabs.
    func openGrid() {
        prepareGrid()
        settleIntoCard()
    }

    private func prepareGrid() {
        finishReveal()
        closeStrip()
        guard !isGridShown else { return }
        let cards = browser.cards, geometry = gridGeometry(count: cards.count)
        gridScroll = geometry.scroll(showing: index(in: cards))
        gridRow = geometry.row(at: gridScroll)
        isGridShown = true
        isPageParked = false
    }

    private func settleIntoCard() {
        gridOpened = .now
        animate(Feel.page) {
            isGridOpen = true
            isBarHidden = false
            place = .card
        } done: { [self] in
            // The card draws the same page from its own small picture, or a mask.
            if isGridOpen, place == .card { isPageParked = true }
        }
    }

    /// Goes back to the page.
    func closeGrid() {
        guard isGridShown else { return }
        isPageParked = false
        animate(Feel.page) {
            isGridOpen = false
            place = .full
        } done: { [self] in
            if !isGridOpen, place == .full { isGridShown = false }
        }
    }

    /// The first tap opens all tabs at once.
    ///
    /// A second one right after goes to the last tab instead.
    func tapTabs(at point: CGPoint) {
        guard isGridOpen else { return openGrid() }
        if let gridOpened, ContinuousClock.now - gridOpened < Feel.doubleTap, let last = browser.last {
            thuds += 1
            return show(last, from: point)
        }
        closeGrid()
    }

    // MARK: Drag the main button up

    /// The page leaves its place and follows the finger.
    func startLift() {
        touch?.mode = .lift
        toast = nil
        prepareGrid()
        thuds += 1
        held = pane(of: browser.tab)
        place = .held
        animate(Feel.page) { held = heldRect }
    }

    /// Keeps the page under the finger.
    func moveLift() {
        // The first moments still catch up with the finger, then the page follows it exactly.
        let rect = heldRect
        if let touch, touch.start.y - touch.last.y < 90 {
            withAnimation(.interactiveSpring(response: 0.16, dampingFraction: 0.9)) { held = rect }
        } else {
            held = rect
        }
    }

    /// Opens all tabs, or puts the page back.
    func endLift(_ touch: Touch) {
        if touch.start.y - touch.last.y < 60 || touch.velocity.height > 500 {
            closeGrid()
        } else {
            thuds += 1; settleIntoCard()
        }
    }

    /// The page hangs from the finger and gets smaller on the way up.
    private var heldRect: CGRect {
        let pane = pane(of: browser.tab)
        guard let touch else { return pane }
        let size = pane.size, travel = touch.start.y - touch.last.y
        let amount = min(max(travel / 320, 0), 1), follow = min(max(travel / 90, 0), 1), scale = 1 - 0.5 * amount
        let width = size.width * scale, height = size.height * scale
        let bottom = pane.maxY + (touch.last.y - 34 - pane.maxY) * follow
        return CGRect(
            x: pane.midX - width / 2 + (touch.last.x - touch.start.x) * 0.7 * follow, y: bottom - height, width: width,
            height: height)
    }
}
