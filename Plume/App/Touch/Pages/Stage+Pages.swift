import SwiftUI

/// Changing pages. Each change opens as a circle from where the finger let go.
extension Stage {
    /// The tabs whose pages exist on screen.
    ///
    /// A neighbor joins them when a finger comes down on the main button, so memory and the first page of a cold start
    /// only pay for what can be seen.
    var mounted: [TouchTab] {
        var tabs = browser.group(of: browser.tab)
        let old = reveal?.oldTab.map { browser.group(of: $0) } ?? []
        let sides = [beside.before, beside.after].compactMap(\.self).flatMap { browser.group(of: $0) }
        for tab in old + sides + [leaving?.tab].compactMap(\.self) where !tabs.contains(where: { $0 === tab }) {
            tabs.append(tab)
        }
        return tabs
    }

    /// Brings a tab to the screen.
    ///
    /// - Parameters:
    ///   - tab: A tab of the space on screen.
    ///   - point: Where the circle opens.
    func show(_ tab: TouchTab, from point: CGPoint) {
        guard tab !== browser.tab else { return isGridShown ? closeGrid() : () }
        // A pinned site beside a waiting half opens there a second time. Any other half is already on screen.
        if browser.pair?.contains(tab) == true, isGridShown || browser.waitingSide == nil || !browser.canJoin(tab) {
            guard isGridShown else { return focus(tab) }
            browser.select(tab)
            return closeGrid()
        }
        if fill(with: tab, from: point) { return }
        if tab.isPinned, tab.record?.state == .closed, tab.model === browser.tabs {
            return change(from: point) { browser.openPin(tab.id) }
        }
        change(from: point) { browser.select(tab) }
    }

    /// Brings a space to the screen, or its cards while all tabs are open.
    ///
    /// - Parameters:
    ///   - space: The space.
    ///   - point: Where the circle opens.
    func show(_ space: TouchSpace, from point: CGPoint) {
        guard space.id != browser.space.id else { return }
        if isGridOpen {
            return animate(Feel.page) {
                browser.select(space.id); gridScroll = 0; gridRow = 0
            }
        }
        change(from: point) { browser.select(space.id) }
    }

    /// Opens a new tab.
    ///
    /// - Parameters:
    ///   - address: Its page, or nil for the start page.
    ///   - point: Where the circle opens.
    func newTab(_ address: WebAddress? = nil, from point: CGPoint) {
        var isAdded = true
        change(from: point) { isAdded = browser.addTab(address) }
        if !isAdded { say(String(localized: "This space is full")) }
    }

    /// Shows the start page with the address field ready for typing.
    /// - Parameter point: Where the page opens.
    func newSearch(from point: CGPoint) {
        newTab(from: point)
        if browser.tab.isBlank { open(.search) }
    }

    /// Opens a private start page from either strip, closing the grid if necessary.
    /// - Parameter point: Where the private page opens.
    func newPrivateTab(from point: CGPoint) {
        guard browser.tabs.ready else { return }
        change(from: point) {
            if !browser.newPrivateTab() { say(String(localized: "This space is full")) }
        }
    }

    /// Opens a pinned site from the start page.
    ///
    /// - Parameters:
    ///   - id: The pin.
    ///   - point: Where it stands.
    func openPin(_ id: UUID, from point: CGPoint) {
        if fill(with: browser.handle(id), from: point) { return }
        change(from: point) { browser.openPin(id) }
    }

    /// Opens the chosen site in the half of a split that still shows a start page.
    ///
    /// The pinned site on the other half opens a second time.
    ///
    /// - Returns: False when no half waits, or the tab can’t stand in one.
    private func fill(with tab: TouchTab, from point: CGPoint) -> Bool {
        guard let side = browser.waitingSide, let pair = browser.pair, browser.tab.isBlank || !pair.contains(tab),
            browser.canJoin(tab)
        else { return false }
        if isGridShown {
            // The card of another split opens as it is.
            guard browser.split(of: tab) == nil else { return false }
            change(from: point) { browser.pair(tab, on: side, with: pair[side.other]) }
        } else {
            put(tab, on: side, from: point)
        }
        return true
    }

    /// Closes a tab, which can come back for a moment.
    ///
    /// - Parameters:
    ///   - tab: A tab of the space on screen.
    ///   - point: Where the next page opens.
    func closeTab(_ tab: TouchTab, from point: CGPoint) {
        if browser.pair?.contains(tab) == true, !isGridOpen {
            grow(over: tab) { browser.close(tab) }
        } else if tab === browser.tab, !isGridOpen {
            change(from: point) { browser.close(tab) }
        } else {
            animate(Feel.page) { browser.close(tab) }
        }
        thuds += 1
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: Feel.undoTime)
            if !Task.isCancelled { animate(Feel.drop) { browser.forgetClosed() } }
        }
    }

    /// Closes every open tab of the space.
    ///
    /// Pins stay on the shelf.
    ///
    /// - Parameter tabs: The tabs the person was asked about. Nothing closes once others are on screen.
    func closeAll(of tabs: TabsModel) {
        guard tabs === browser.tabs else { return }
        closing?.cancel()
        thuds += 1
        if isGridShown {
            animate(Feel.page) { browser.closeAll() }
        } else {
            change(from: frame(.tabs).center) { browser.closeAll() }
        }
    }

    /// Closes private browsing and shows the space it covered.
    func endPrivate() { change(from: lastTap) { browser.endPrivate() } }

    /// Brings back the tab that just closed.
    ///
    /// - Parameter point: Where its page opens.
    func undoClose(from point: CGPoint) {
        closing?.cancel()
        thuds += 1
        if reopenSplit() { return }
        if browser.closed?.wasCurrent == true, !isGridOpen {
            change(from: point) { browser.reopen() }
        } else {
            animate(Feel.page) { browser.reopen() }
        }
    }

    /// Moves to another tab.
    ///
    /// The old one stays alive behind the opening circle. The change itself isn’t animated: the circle shows it, and
    /// the bar animates by itself.
    ///
    /// - Parameters:
    ///   - point: Where the circle opens.
    ///   - change: Chooses the other tab. It runs at once.
    func change(from point: CGPoint, _ change: () -> Void) {
        // The bar returns first. SwiftUI draws what changed before an animation starts, so a button that depends on the
        // tab and on the bar would draw once too early and keep its folded place.
        setBarHidden(false)
        finishReveal()
        let old = browser.tab, overGrid = isGridShown
        reveal = Reveal(old: overGrid ? .grid : .tab(old), center: point)
        revealRadius = 24
        place = .full
        isPageParked = false
        isGridOpen = false
        scrollRun = 0
        change()
        guard browser.tab !== old || overGrid else { return finishReveal() }
        guard !reduceMotion else { return finishReveal() }
        grow(after: nil)
    }

    /// Moves inside the same tab: back, forward, reload, a link or an address.
    ///
    /// - Parameters:
    ///   - point: Where the circle opens.
    ///   - change: What happens to the tab.
    func navigate(from point: CGPoint, _ change: @escaping (TouchTab) -> Void) {
        let tab = browser.tab
        cover(tab, from: point)
        change(tab)
        grow(after: tab)
    }

    /// Goes back one page, or to the start page that opened a pin.
    ///
    /// - Parameter point: Where the circle opens.
    func goBack(from point: CGPoint) {
        let tab = browser.tab
        let hasPage = tab.page?.canGoBack == true || tab.page?.failure != nil && tab.browser?.phase == .ready
        if hasPage { return navigate(from: point) { _ = $0.goBack() } }
        guard tab.canReturnToStart else { return }
        change(from: point) { browser.tabs.showStartPage() }
    }

    /// Goes to the next page.
    ///
    /// - Parameter point: Where the circle opens.
    func goForward(from point: CGPoint) { navigate(from: point) { $0.goForward() } }

    /// Loads the page again.
    ///
    /// - Parameter point: Where the circle opens.
    func reload(from point: CGPoint) {
        guard !browser.tab.isBlank else { return }
        navigate(from: point) { $0.reload() }
    }

    /// Puts the system’s copy of the old page behind the live one, which then opens as a circle.
    private func cover(_ tab: TouchTab, from point: CGPoint) {
        finishReveal()
        setBarHidden(false)
        // Nothing copies a private page, not even for a moment.
        guard !reduceMotion, tab === browser.tab, !browser.space.isPrivate || tab.isBlank else { return }
        let pane = pane(of: tab)
        if tab.isBlank {
            reveal = Reveal(old: .start(pane), center: point)
        } else {
            // The render server already has these pixels, so the copy costs no drawing and never leaves memory.
            // Its container also has the color beside the page, so the copy keeps its shape.
            guard !tab.failed, let picture = tab.document?.superview?.snapshotView(afterScreenUpdates: false) else {
                return
            }
            reveal = Reveal(old: .picture(picture, pane), center: point)
        }
        revealRadius = 0
    }

    /// Opens the circle, once the next page has something to show.
    ///
    /// - Parameter tab: The tab that loads, or nil when its page is already there.
    func grow(after tab: TouchTab?) {
        guard let id = reveal?.id else { return }
        revealWait?.cancel()
        revealWait = Task {
            await nextFrame()
            if let tab { await waitForContent(of: tab) }
            guard !Task.isCancelled, reveal?.id == id else { return }
            animate(Feel.circle) {
                revealRadius = fullRadius
            } done: { [self] in
                if reveal?.id == id { finishReveal() }
            }
        }
    }

    private func waitForContent(of tab: TouchTab) async {
        for step in 0..<40 {
            if tab.isBlank || tab.failed || (step > 6 && tab.progress > 0.4) || (step > 6 && !tab.isLoading) { return }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        }
    }

    private var fullRadius: CGFloat { hypot(window.size.width, window.size.height) + 40 }

    /// Ends the change of pages at once.
    func finishReveal() {
        if leaving != nil { leaving = nil }
        revealWait?.cancel()
        revealWait = nil
        guard let reveal else { return }
        if case .grid = reveal.old { isGridShown = false }
        self.reveal = nil
    }

    // MARK: Links and addresses

    /// A page began to load by itself right after a touch, so the next one opens from the finger.
    ///
    /// - Parameter tab: The tab that loads.
    func followed(_ tab: TouchTab) {
        guard tab === browser.tab, reveal == nil, place == .full, let tapped,
            ContinuousClock.now - tapped < .milliseconds(700)
        else { return }
        self.tapped = nil
        cover(tab, from: lastTap)
        grow(after: tab)
    }

    /// Opens an address, or searches for words.
    ///
    /// - Parameter text: What a person typed.
    func go(to text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return closeCard() }
        guard let address = SearchProviders.shared.submitted(text) else {
            // The window asks for a search engine instead.
            if SearchProviders.shared.lacksEngine(for: text) { return }
            return say(String(localized: "Check the address"))
        }
        go(to: address)
    }

    /// Opens a checked address in the tab on screen.
    ///
    /// - Parameter address: The destination.
    func go(to address: WebAddress) {
        let point = isMac ? macFrame(of: .search).center : frame(.main).center
        closeCard()
        // A file keeps its tab. The website opens beside it.
        guard browser.tab.file == nil else { return newTab(address, from: point) }
        navigate(from: point) { [self] tab in
            if !tab.open(address) { say(String(localized: "This page can’t leave now")) }
        }
    }

    /// Opens the feather game over the window.
    ///
    /// Private browsing leaves nothing behind.
    func play() {
        closeCard()
        game = browser.space.isPrivate ? .forgotten : .saved
    }

    /// Whether ``visit(_:)`` has a tab for a page: an empty one on screen, or room for another.
    var canVisit: Bool { browser.tabs.ready && (browser.tab.isBlank || browser.tabs.session.tabs.count < 1000) }

    /// Opens a page from one of the app’s own screens.
    ///
    /// A website on screen keeps its tab.
    ///
    /// - Parameter address: The destination.
    func visit(_ address: WebAddress) {
        if browser.tab.isBlank { go(to: address) } else { newTab(address, from: lastTap) }
    }

    // MARK: Pull the page down

    /// Follows a finger on the page.
    ///
    /// - Parameters:
    ///   - start: Where it came down.
    ///   - point: Where it is.
    func pagePulled(start: CGPoint, to point: CGPoint) {
        lastTap = start
        // A finger on a pinned site moves that, not the page.
        guard shelf.held == nil else { return }
        let dx = point.x - start.x, dy = point.y - start.y
        if hypot(dx, dy) > Feel.slop { keepsBar = false; tapped = nil }
        if pullAllowed == nil, hypot(dx, dy) > Feel.slop {
            pullAllowed =
                dy > abs(dx) && edge == nil && card == nil && !isStripOpen && !isGridShown
                && !(isMac && browser.tab.isBlank) && browser.tab.isAtTop(under: start)
        }
        guard pullAllowed == true else { return }
        pull = min(max((dy - 12) * 0.5, 0), 104)
        // The Mac style only loads the page again, as on the Mac. Its sidebar closes and opens tabs.
        let choice: PullChoice = isMac ? .reload : dx < -44 ? .close : dx > 44 ? .newTab : .reload
        if choice != pullChoice {
            if pull > Feel.pullArmed { ticks += 1 }
            animate(Feel.key) { pullChoice = choice }
        }
    }

    /// Follows two fingers on a trackpad, which only load the page again.
    ///
    /// - Parameter distance: How far the page went past its top, or nothing once the fingers let go.
    func trackpadPulled(_ distance: CGFloat?) {
        guard let distance else { return pageReleased(cancelled: false) }
        guard edge == nil, card == nil, !isStripOpen, !isGridShown, !browser.tab.isBlank else { return }
        pullChoice = .reload
        pull = min(distance, 104)
    }

    /// The finger left the page.
    ///
    /// - Parameter cancelled: Whether the system took the touch.
    func pageReleased(cancelled: Bool) {
        defer { pullAllowed = nil }
        guard pull > 0 else { return }
        let choice = pullChoice, isArmed = pull > Feel.pullArmed, point = pullFrame(choice).center
        animate(Feel.page) {
            pull = 0
        } done: { [self] in
            if pull == 0 { pullChoice = .reload }
        }
        guard isArmed, !cancelled else { return }
        thuds += 1
        switch choice {
        case .close: closeTab(browser.tab, from: point)
        case .reload: reload(from: point)
        case .newTab: newTab(from: point)
        }
    }

    // MARK: Swipe from the edge

    /// Follows a swipe from the side of the screen.
    ///
    /// - Parameters:
    ///   - isForward: Whether it began on the right.
    ///   - start: Where it came down.
    ///   - point: Where it is.
    func edgeMoved(isForward: Bool, start: CGPoint, to point: CGPoint) {
        if edge == nil { focus(tab(at: start)) }
        let travel = max(0, isForward ? start.x - point.x : point.x - start.x)
        let isPossible = isForward ? browser.tab.canGoForward : browser.tab.canGoBack
        let next = EdgePull(isForward: isForward, travel: travel, y: point.y, isPossible: isPossible)
        if next.isArmed, edge?.isArmed != true { thuds += 1 }
        if next.isArmed != edge?.isArmed { animate(Feel.key) { edge = next } } else { edge = next }
    }

    /// The finger left the side of the screen.
    ///
    /// - Parameter cancelled: Whether the system took the touch.
    func edgeReleased(cancelled: Bool) {
        guard let edge else { return }
        let point = edgeFrame(edge).center
        animate(Feel.drop) { self.edge = nil }
        guard edge.isArmed, !cancelled else { return }
        if edge.isForward { goForward(from: point) } else { goBack(from: point) }
    }
}
