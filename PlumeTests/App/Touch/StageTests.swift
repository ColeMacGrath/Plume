import SwiftUI
import Testing
@testable import Plume

/// Moves a finger over the bar, its strips, the shelf and the page, and checks what letting go does.
@MainActor struct StageTests {
    private let stage: Stage
    private var browser: TouchBrowser { stage.browser }

    init() {
        stage = Stage(TouchBrowser(WindowSessions()), settings: SettingsModel())
        stage.window = BarGeometry(
            size: CGSize(width: 402, height: 874), insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0))
        // Pages change at once, so nothing waits for a circle.
        stage.reduceMotion = true
    }

    private func open(_ sites: [String] = []) async throws {
        _ = await browser.open(nil, last: nil)
        try #require(browser.tabs.ready)
        for site in sites {
            let address = try #require(AddressInput.destination(site))
            try #require(browser.tab.isBlank ? browser.tabs.visitFromStart(address) : browser.addTab(address))
            // The list learns the address once the page arrives. Nothing loads here, so say that it did.
            browser.tab.page?.location = .web(address, secure: true)
        }
    }

    private func middle(_ control: BarControl) -> CGPoint { stage.geometry.rest(control).center }

    private func move(_ control: BarControl, to point: CGPoint, velocity: CGSize = .zero) {
        let start = middle(control)
        // The first report of a touch only says where the finger came down.
        if stage.touch == nil { stage.fingerMoved(control, start: start, to: start, velocity: .zero) }
        stage.fingerMoved(control, start: start, to: point, velocity: velocity)
    }

    private func slot(_ action: StripItem.Action) throws -> CGPoint {
        let index = try #require(stage.strip?.items.firstIndex { $0.action == action })
        return try #require(stage.stripGeometry).slots[index]
    }

    /// Tab commands wrap in display order and stay out of other presentations.
    @Test func menuCommands() async throws {
        #expect(stage.commandTarget == nil)
        try await open(["birds.example", "nests.example"])
        let last = browser.tab
        try #require(stage.commandTarget === stage)
        stage.cycleTab(1)
        #expect(browser.tab !== last)
        stage.cycleTab(-1)
        #expect(browser.tab === last)
        #expect(!browser.tabs.closeShortcutTargetsWindow)
        stage.sheet = .settings
        #expect(stage.commandTarget == nil)
        stage.sheet = nil
        stage.card = .question
        #expect(stage.commandTarget == nil)
        stage.card = nil
        stage.isGridShown = true
        #expect(stage.commandTarget == nil)
        stage.isGridShown = false
        stage.isClosingAll = true
        #expect(stage.commandTarget == nil)
        stage.isClosingAll = false
        #expect(stage.commandTarget === stage)
    }

    /// The window shortcut fallback applies only to a final empty Start page.
    @Test func closeTabOrWindow() async throws {
        try await open()
        #expect(browser.tabs.closeShortcutTargetsWindow)
        let address = try #require(AddressInput.destination("birds.example"))
        try #require(browser.tabs.visitFromStart(address))
        #expect(!browser.tabs.closeShortcutTargetsWindow)
        try #require(browser.addTab())
        #expect(!browser.tabs.closeShortcutTargetsWindow)
    }

    @Test func homeScreenMenu() throws {
        let items = try #require(
            Bundle.main.object(forInfoDictionaryKey: "UIApplicationShortcutItems") as? [[String: String]])
        let types = items.compactMap { $0["UIApplicationShortcutItemType"] }
        #expect(types == HomeAction.allCases.map(\.rawValue))
        let window = HomeActions(), other = HomeActions()
        for item in items {
            let type = try #require(item["UIApplicationShortcutItemType"])
            #expect(item["UIApplicationShortcutItemIconSymbolName"]?.isEmpty == false)
            #expect(item["UIApplicationShortcutItemTitle"]?.isEmpty == false)
            #expect(window.receive(type))
            #expect(!window.receive("https://birds.example"))
            #expect(other.take() == nil)
            #expect(window.take()?.rawValue == type)
            #expect(window.take() == nil)
        }
    }

    @Test func homeScreenDestinations() async throws {
        try await open(["birds.example"])
        let first = browser.tab
        stage.perform(.privateTab)
        try #require(browser.space.isPrivate)
        let limit = ContinuousClock.now + .seconds(3)
        while !browser.tabs.ready, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(browser.tabs.ready && browser.tab.isBlank)
        stage.privateLocked = true
        #expect(stage.commandTarget == nil)
        stage.privateLocked = false
        #expect(stage.commandTarget === stage)
        stage.perform(.bookmarks)
        #expect(stage.sheet == .bookmarks && browser.tab === first && browser.secret != nil)
        stage.perform(.downloads)
        #expect(stage.sheet == .downloads && browser.tab === first)
        stage.perform(.newTab)
        #expect(stage.sheet == nil && browser.tab.isBlank && !browser.space.isPrivate)
        stage.ask(true)
        stage.perform(.privateTab)
        #expect(stage.card == .question && !browser.space.isPrivate)
    }

    // MARK: Pages from the app’s own screens

    @Test func `A page from Settings uses an empty tab and leaves a website alone`() async throws {
        try await open()
        let policy = try #require(WebsitePage.privacy.address()), help = try #require(WebsitePage.support.address())
        try #require(stage.canVisit)
        stage.visit(policy)
        #expect(browser.list.count == 1 && !browser.tab.isBlank)
        browser.tab.page?.location = .web(policy, secure: true)
        let first = browser.tab
        stage.visit(help)
        #expect(browser.list.count == 2 && browser.tab !== first)
        #expect(first.record?.address?.url == policy.url)
    }

    @Test func `A full space leaves a page from Settings to the system`() async throws {
        try await open(["birds.example"])
        let address = try #require(WebsitePage.support.address())
        while browser.tabs.session.tabs.count < 1000 { try #require(browser.tabs.openTab(address, selecting: false)) }
        #expect(!stage.canVisit)
    }

    // MARK: Taps, holds and slides

    @Test func `A tap opens the search and a second touch closes it`() async throws {
        try await open()
        move(.main, to: middle(.main))
        stage.fingerUp(.main, held: 0.05)
        #expect(stage.card == .search && stage.strip == nil)
        move(.main, to: middle(.main))
        stage.fingerUp(.main, held: 0.05)
        #expect(stage.card == nil)
    }

    /// A frozen app runs its timer late, so the times of the touch decide.
    @Test(arguments: [(0.7, true), (0.161, true), (0.1, false)])
    func `A hold counts by the times of the touch`(held: TimeInterval, opens: Bool) async throws {
        try await open(["birds.example"])
        for control in [BarControl.main, .tabs] {
            move(control, to: middle(control))
            stage.holding?.cancel()
            stage.fingerUp(control, held: held)
            #expect((stage.strip?.control == control && stage.strip?.isSticky == true) == opens)
            stage.closeStrip()
            stage.closeCard()
            stage.closeGrid()
            stage.strip = nil
        }
    }

    @Test func `Letting go on an item does it, and pulling back does nothing`() async throws {
        try await open(["birds.example", "nests.example"])
        let start = middle(.tabs)
        move(.tabs, to: CGPoint(x: start.x, y: start.y - 20))
        try #require(stage.mode == .menu && stage.strip?.control == .tabs)
        move(.tabs, to: try slot(.close))
        #expect(stage.hover != nil && !stage.isFurther)
        move(.tabs, to: CGPoint(x: start.x, y: start.y + 4))
        #expect(stage.hover == nil && stage.touch?.isBack == true)
        stage.fingerUp(.tabs, held: 1)
        #expect(browser.list.count == 2 && !stage.isStripOpen)
        move(.tabs, to: CGPoint(x: start.x, y: start.y - 20))
        move(.tabs, to: try slot(.close))
        stage.fingerUp(.tabs, held: 1)
        #expect(browser.list.count == 1 && browser.closed != nil)
        #expect(stage.label.text == String(localized: "Undo close"))
        stage.tap(.main)
        #expect(browser.list.count == 2)
    }

    @Test func `New tab leads to private browsing beyond the split threshold and can be pulled back`() async throws {
        try await open(["birds.example"])
        let start = middle(.main), ordinary = browser.tab
        move(.main, to: start)
        stage.openStrip()
        let item = try slot(.newTab)
        let far = CGPoint(x: item.x, y: start.y - Feel.carryStart - 30)
        move(.main, to: item)
        move(.main, to: far)
        try #require(stage.isFurther && stage.carry == nil)
        move(.main, to: item)
        #expect(!stage.isFurther && stage.hover != nil)
        move(.main, to: far)
        stage.fingerUp(.main, held: 1)
        #expect(browser.space.isPrivate && browser.tabs.isPrivate && !stage.isClosingAll)
        browser.endPrivate()
        #expect(browser.tab === ordinary && browser.list.count == 1)
    }

    @Test(arguments: [false, true])
    func `The plus offers a private tab and pulling back cancels`(cancel: Bool) async throws {
        try await open(["birds.example"])
        stage.openGrid()
        let start = stage.frame(.main).center
        stage.fingerMoved(.main, start: start, to: start, velocity: .zero)
        stage.openStrip()
        let item = try slot(.privateTab)
        stage.fingerMoved(.main, start: start, to: item, velocity: .zero)
        if cancel { stage.fingerMoved(.main, start: start, to: start, velocity: .zero) }
        stage.fingerUp(.main, held: 1)
        #expect(browser.space.isPrivate == !cancel)
        #expect(stage.isGridOpen == cancel)
    }

    @Test func `Tapping the plus still opens an ordinary start page`() async throws {
        try await open(["birds.example"])
        stage.openGrid()
        stage.tap(.main)
        #expect(!stage.isGridOpen && !browser.space.isPrivate && browser.tab.isBlank && browser.list.count == 2)
    }

    // MARK: The way back in

    @Test func `More opens without a second drop over the card`() async throws {
        try await open(["birds.example"])
        stage.reduceMotion = false
        stage.openStrip(.main, sticky: true)
        try await outOfItsButton()
        let index = try #require(stage.strip?.items.firstIndex { $0.action == .more })
        stage.setHover(index)
        stage.fire(index)
        #expect(stage.card == .more)
        #expect(stage.flying == nil)
        #expect(!stage.isStripOpen && stage.hover == nil)
    }

    @Test func `A space flies back with its own mark and color`() async throws {
        try await open()
        let space = browser.space
        browser.select(try #require(browser.spaces.first { $0.isPrivate }).id)
        stage.reduceMotion = false
        stage.openStrip(.spaces, sticky: true)
        try await outOfItsButton()
        let index = try #require(stage.strip?.items.firstIndex { $0.action == .space(space.id) })
        stage.fire(index)
        let flight = try #require(stage.flying)
        #expect(flight.letter == space.letter)
        #expect(flight.color == space.color)
    }

    /// The bar takes the color of the next space at once.
    ///
    /// The strip keeps its own. Without that its glass flashed on the way home.
    @Test func `An open strip keeps the color of its space`() async throws {
        try await open()
        let old = browser.space.color
        stage.openStrip(.spaces, sticky: true)
        browser.select(try #require(browser.spaces.first { $0.isPrivate }).id)
        try #require(browser.space.isPrivate && browser.space.color != old)
        let strip = try #require(stage.strip)
        #expect(strip.color == old && strip.items.allSatisfy { strip.glass(of: $0) == old })
        #expect(StripItem(action: .close, title: "", symbol: "").isDestructive)
        #expect(strip.glass(of: StripItem(action: .close, title: "", symbol: "")) == .red)
    }

    /// More becomes the card, so its key has no button to fly to.
    @Test(
        arguments: [
            (.reload, .main), (.newTab, .tabs), (.close, .tabs), (.more, nil),
        ] as [(StripItem.Action, BarControl?)])
    func `Every item knows where it lands`(action: StripItem.Action, landing: BarControl?) async throws {
        try await open(["birds.example"])
        let item = try #require(stage.items(for: .main).first { $0.action == action })
        #expect(stage.landing(of: item, from: .main) == nil)
        stage.reduceMotion = false
        #expect(stage.landing(of: item, from: .main) == landing)
    }

    @Test func `A closed strip is gone and the next one starts fresh`() async throws {
        try await open(["birds.example"])
        for _ in 0..<2 {
            stage.openStrip(.main, sticky: true)
            try await outOfItsButton()
            #expect(stage.strip?.isClosing == false && stage.strip?.landing == nil)
            stage.closeStrip(landing: .tabs)
            stage.closeStrip()
            #expect(!stage.isStripOpen && stage.hover == nil)
            let limit = ContinuousClock.now + .seconds(3)
            while stage.strip != nil, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
            #expect(stage.strip == nil)
        }
    }

    private func outOfItsButton() async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while !stage.isStripOpen, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(stage.isStripOpen)
    }

    // MARK: Close all tabs

    @Test func `Dragging Close tab on asks about all tabs, and only a yes closes them`() async throws {
        try await open(["birds.example", "nests.example"])
        let start = middle(.main)
        move(.main, to: start)
        stage.openStrip()
        let item = try slot(.close)
        move(.main, to: item)
        let far = CGPoint(x: item.x, y: start.y - Feel.furtherStart - 10)
        move(.main, to: far)
        #expect(stage.isFurther)
        move(.main, to: item)
        #expect(!stage.isFurther && stage.hover != nil)
        move(.main, to: far)
        stage.fingerUp(.main, held: 1)
        #expect(stage.isClosingAll && browser.list.count == 2)
        stage.isClosingAll = false
        #expect(browser.list.count == 2)
        stage.closeAll()
        #expect(browser.list.count == 1 && browser.tab.isBlank)
    }

    @Test func `Close all tabs stands behind Close tab only with several tabs`() async throws {
        try await open(["birds.example"])
        let single = try #require(stage.items(for: .main).last)
        #expect(single.action == .close && !single.closesAll && single.further == nil)
        browser.tabs.togglePin(browser.tab.id)
        try #require(browser.addTab(AddressInput.destination("nests.example")))
        for control in [BarControl.main, .tabs] {
            let last = try #require(stage.items(for: control).last)
            // An open pinned site counts like any other tab.
            #expect(last.action == .close && last.closesAll && last.further?.action == .closeAll)
        }
    }

    // MARK: What a strip offers

    @Test func `A start page offers only what works there`() async throws {
        try await open()
        #expect(stage.items(for: .main).map(\.action) == [.newTab, .more])
        #expect(stage.items(for: .tabs).map(\.action) == [.tab(browser.tab.id)])
        stage.hasCopiedSite = true
        #expect(stage.items(for: .main).map(\.action) == [.visit, .newTab, .more])
        #expect(stage.items(for: .back).isEmpty && stage.items(for: .forward).isEmpty)
        #expect(stage.items(for: .spaces).last?.symbol == "theatermasks.fill")
    }

    @Test func `A website offers at most seven items`() async throws {
        try await open(["birds.example"])
        #expect(stage.items(for: .main).map(\.action) == [.reload, .share, .copy, .newTab, .more, .close])
        stage.hasCopiedSite = true
        #expect(stage.items(for: .main).map(\.action) == [.reload, .share, .copy, .visit, .newTab, .more, .close])
        for site in ["a", "b", "c", "d", "e", "f", "g"] { browser.addTab(AddressInput.destination(site + ".example")) }
        #expect(stage.items(for: .tabs).count == 6)
        #expect(stage.items(for: .main).allSatisfy { !$0.title.isEmpty && !$0.symbol.isEmpty })
    }

    /// The clipboard gets the checks of a typed address and can never become a search.
    @Test(arguments: [
        "plain words", "hunter2", "", "javascript:alert(1)", "file:///etc/hosts", "data:text/html,<p>Hi</p>",
        "about:blank", "https://user:secret@example.com/", "tel:123",
    ])
    func `Copied text that isn’t a website opens nothing`(text: String) {
        #expect(AddressInput.destination(text, search: { _ in nil }) == nil)
    }

    // MARK: Swiping and pulling

    @Test func `Swiping the address changes tab and adds one past the last`() async throws {
        try await open(["birds.example", "nests.example"])
        let tabs = browser.list, start = middle(.main)
        func swipe(_ distance: CGFloat) {
            move(.main, to: start)
            move(.main, to: CGPoint(x: start.x + distance / 4, y: start.y))
            move(.main, to: CGPoint(x: start.x + distance, y: start.y))
            stage.fingerUp(.main, held: 0.3)
            stage.finishSlide()
        }
        try #require(browser.tab === tabs[1])
        swipe(40)
        #expect(browser.tab === tabs[1])
        swipe(150)
        #expect(browser.tab === tabs[0])
        // Nothing stands before the first tab.
        swipe(150)
        #expect(browser.tab === tabs[0] && browser.list.count == 2)
        swipe(-150)
        #expect(browser.tab === tabs[1])
        swipe(-150)
        #expect(browser.list.count == 3 && browser.tab.isBlank)
    }

    @Test(arguments: [(0, PullChoice.reload), (-80, .close), (80, .newTab)] as [(CGFloat, PullChoice)])
    func `Pulling down chooses by direction`(dx: CGFloat, choice: PullChoice) async throws {
        try await open(["birds.example"])
        let start = CGPoint(x: 200, y: 300)
        stage.pagePulled(start: start, to: CGPoint(x: 200, y: 320))
        #expect(stage.isPulling && !stage.isPullArmed)
        stage.pagePulled(start: start, to: CGPoint(x: 200 + dx, y: 480))
        #expect(stage.isPullArmed && stage.pullChoice == choice)
        #expect(stage.label.text == choice.title)
        stage.pageReleased(cancelled: true)
        #expect(!stage.isPulling && browser.list.count == 1)
    }

    @Test func `Pulling sideways first or over a card never reloads`() async throws {
        try await open(["birds.example"])
        let start = CGPoint(x: 200, y: 300)
        stage.pagePulled(start: start, to: CGPoint(x: 240, y: 310))
        stage.pagePulled(start: start, to: CGPoint(x: 240, y: 500))
        #expect(!stage.isPulling)
        stage.pageReleased(cancelled: false)
        stage.open(.more)
        stage.pagePulled(start: start, to: CGPoint(x: 200, y: 500))
        #expect(!stage.isPulling)
    }

    @Test func `The bar shrinks while reading and comes back on the way up`() async throws {
        try await open(["birds.example"])
        func scroll(_ old: CGFloat, _ new: CGFloat) { stage.scrolled(PageMotion(old: old, new: new, top: 0)) }
        scroll(100, 110)
        #expect(!stage.isPill)
        scroll(110, 140)
        #expect(stage.isPill && !stage.isVisible(.tabs))
        scroll(140, 130)
        #expect(stage.isPill)
        scroll(130, 100)
        #expect(!stage.isPill)
        scroll(100, 200)
        #expect(stage.isPill)
        scroll(200, 2)
        #expect(!stage.isPill)
    }

    // MARK: Cards and questions

    /// The page waits for the answer, so nothing may cover the question or take its place.
    @Test func `A question of the page stays until it has an answer`() async throws {
        try await open(["birds.example"])
        stage.openGrid()
        stage.ask(true)
        #expect(stage.card == .question && !stage.isGridOpen)
        stage.open(.search)
        stage.closeCard()
        #expect(stage.card == .question)
        stage.ask(false)
        #expect(stage.card == nil)
    }

    @Test func `The system taking the touch leaves nothing half done`() async throws {
        try await open(["birds.example", "nests.example"])
        let start = middle(.main)
        for end in [CGPoint(x: start.x + 90, y: start.y), CGPoint(x: start.x, y: start.y - 200)] {
            move(.main, to: start)
            move(.main, to: end)
            stage.fingerLost()
            #expect(stage.touch == nil && stage.slide == 0 && !stage.isGridOpen && stage.carry == nil)
            #expect(browser.list.count == 2)
            stage.isGridShown = false
        }
    }

    // MARK: Two pages

    @Test func `A tab pulled out of the strip opens on the half under the finger`() async throws {
        try await open(["birds.example", "nests.example"])
        let tabs = browser.list, start = middle(.tabs)
        move(.tabs, to: CGPoint(x: start.x, y: start.y - 20))
        move(.tabs, to: try slot(.tab(tabs[0].id)))
        move(.tabs, to: CGPoint(x: start.x, y: start.y - Feel.carryStart - 20))
        #expect(stage.mode == .carry && stage.carry?.tab === tabs[0] && stage.carry?.side == .second)
        move(.tabs, to: CGPoint(x: 200, y: 150))
        #expect(stage.carry?.side == .first && stage.splitGuide?.chosen == .first)
        #expect(stage.name(of: .first) == String(localized: "Top"))
        stage.fingerUp(.tabs, held: 1)
        #expect(browser.pair?.first === tabs[0] && browser.pair?.second === tabs[1])
        #expect(stage.carry == nil)
    }

    @Test func `A partly folded iPhone Duo always keeps its gap`() async throws {
        try await open(["birds.example"])
        stage.wantsNoGap = true
        #expect(stage.hidesGap)
        stage.window.fold = CGRect(x: 0, y: 430, width: 402, height: 14)
        #expect(!stage.hidesGap)
        stage.window.fold = nil
        #expect(stage.hidesGap)
    }

    @Test func `Dragging the separator to the side closes the small half`() async throws {
        try await open(["birds.example", "nests.example"])
        let tabs = browser.list
        try #require(browser.pair(tabs[1], on: .second, with: tabs[0]))
        stage.dividerMoved(by: CGSize(width: 0, height: 60))
        #expect(browser.share > 0.5 && stage.closingPane == nil)
        stage.dividerMoved(by: CGSize(width: 0, height: 500))
        #expect(browser.share == 1 - PaneGeometry.least && stage.closingPane == .second)
        stage.dividerReleased(cancelled: true)
        #expect(browser.pair != nil)
        stage.dividerMoved(by: CGSize(width: 0, height: 500))
        stage.dividerReleased(cancelled: false)
        #expect(browser.pair == nil && browser.tab === tabs[0] && browser.list.count == 2)
    }

    @Test func `A card joins only a card with room`() async throws {
        try await open(["birds.example", "nests.example", "eggs.example"])
        let tabs = browser.list
        stage.openGrid()
        let cards = browser.cards
        #expect(!stage.canJoin(tabs[0].id, on: cards[0]))
        #expect(!stage.canJoin(UUID(), on: cards[1]))
        stage.join(tabs[0].id, on: cards[1], from: .zero)
        #expect(browser.pair?.contains(tabs[0]) == true && browser.pair?.contains(tabs[1]) == true)
        let shared = try #require(browser.cards.first { $0.isSplit })
        #expect(!stage.canJoin(tabs[2].id, on: shared))
        stage.separate(shared)
        #expect(browser.cards.count == 3)
    }
}
