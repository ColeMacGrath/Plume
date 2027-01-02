import Foundation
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

    /// Waits until the tabs of the space on screen are there.
    private func settle() async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while !browser.tabs.ready, .now < limit { try await Task.sleep(for: .milliseconds(10)) }
        try #require(browser.tabs.ready)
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

    /// A question blocks shortcuts even before SwiftUI puts its card on screen.
    @Test func unansweredQuestionBlocksFindAndClose() async throws {
        try await open(["birds.example", "nests.example"])
        let tab = browser.tab
        let panels = try #require(tab.page?.panels)
        panels.ask(site: "nests.example", kind: .confirm, message: "Continue?") { _ in }
        defer { panels.cancel() }
        try #require(panels.question != nil && stage.card == nil)
        #expect(stage.commandTarget == nil && stage.readablePage == nil)
        stage.closeShortcut(nil)
        #expect(browser.tab === tab && browser.list.count == 2 && panels.question != nil)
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
        try await settle()
        try #require(browser.tabs.ready && browser.tab.isBlank)
        stage.lockPrivate()
        #expect(stage.commandTarget == nil)
        stage.unlockPrivate(.confirmed, byHand: false)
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

    /// All tabs show no more of a private tab than its position, like the overview on the Mac.
    @Test func `A private card says only where it stands`() async throws {
        try await open(["birds.example"])
        #expect(stage.cardTitle(browser.tab) == browser.tab.title)
        stage.perform(.privateTab)
        try await settle()
        for site in ["nests.example", "coast.example"] {
            let address = try #require(AddressInput.destination(site))
            try #require(browser.tab.isBlank ? browser.tabs.visitFromStart(address) : browser.addTab(address))
        }
        let titles = browser.list.map(stage.cardTitle)
        #expect(titles.count == 2 && Set(titles).count == 2 && titles.allSatisfy { !$0.contains("example") })
        #expect(!browser.tabs.allowsPictures)
        // The mask of the card takes over from the page, so the page isn’t drawn under it.
        stage.openGrid()
        let limit = ContinuousClock.now + .seconds(3)
        while !stage.isPageParked, .now < limit { try await Task.sleep(for: .milliseconds(20)) }
        #expect(stage.isPageParked && stage.isGridOpen)
    }

    // MARK: The private lock

    @Test func privateLockBlocksFindAndClose() async throws {
        try await openPrivately()
        let address = try #require(AddressInput.destination("notes.example"))
        try #require(browser.addTab(address))
        let tab = browser.tab
        stage.lockPrivate()
        #expect(stage.commandTarget == nil && stage.readablePage == nil)
        stage.closeShortcut(nil)
        #expect(stage.privateLocked && browser.tab === tab)
    }

    /// Opens private browsing with a half-typed address over it.
    private func openPrivately() async throws {
        try await open(["birds.example"])
        browser.select(try #require(browser.spaces.last).id)
        try await settle()
        try #require(browser.space.isPrivate && browser.tabs.ready)
    }

    @Test func `Locking puts away what was open over private tabs`() async throws {
        try await openPrivately()
        stage.open(.search)
        stage.searchHeight = 200
        stage.sheet = .settings
        stage.isClosingAll = true
        stage.lockPrivate()
        #expect(stage.privateLocked && stage.card == nil && stage.sheet == nil && stage.searchHeight == 0)
        #expect(!stage.isClosingAll)
        browser.leavePrivate()
        #expect(stage.card == nil && !browser.space.isPrivate && browser.secret != nil)
        // An ordinary screen keeps its card, because only the private tabs are covered.
        stage.open(.search)
        stage.lockPrivate()
        #expect(stage.card == .search && stage.privateLocked)
    }

    @Test func `Without a passcode the private tabs wait for a tap by someone who read why`() async throws {
        try await openPrivately()
        stage.lockPrivate()
        stage.unlockPrivate(.noPasscode, byHand: false)
        #expect(stage.privateLocked && stage.hasNoPasscode)
        stage.unlockPrivate(.refused, byHand: true)
        #expect(stage.privateLocked && !stage.hasNoPasscode)
        // A tap on Unlock explains first. Only a tap on Show opens.
        stage.unlockPrivate(.noPasscode, byHand: true)
        #expect(stage.privateLocked && stage.hasNoPasscode)
        stage.unlockPrivate(.noPasscode, byHand: true)
        #expect(!stage.privateLocked && !stage.hasNoPasscode)
        stage.lockPrivate()
        stage.unlockPrivate(.confirmed, byHand: false)
        #expect(!stage.privateLocked)
    }

    // MARK: Links from other apps

    private func web(_ site: String) throws -> IncomingLinks.Destination {
        .web(try #require(AddressInput.destination(site)))
    }

    /// Adds a second space with a link rule.
    private func addStudio() async throws -> SpaceListing {
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1, tint: .iris))
        let directory = browser.root.directory, rules = browser.root.linkRules
        await directory.load()
        try #require(await directory.save(directory.listings + [studio], removing: nil))
        await rules.load()
        await rules.replace([LinkRule(id: "studio.example", target: .space(studio.id))])
        try #require(rules.ready && !rules.failed)
        return studio
    }

    @Test func `A link opens in the space of its rule and nowhere else`() async throws {
        try await open(["birds.example"])
        let first = browser.space.id, studio = try await addStudio()
        #expect(await stage.place(try web("nests.example")) == .here)
        #expect(await stage.place(try web("studio.example")) == .later)
        #expect(browser.space.id == studio.id)
        try await settle()
        #expect(await stage.place(try web("studio.example")) == .here)
        browser.select(first)
        // The rule still names a space that is gone.
        await browser.release(studio.id)
        let directory = browser.root.directory, count = browser.tabs.session.tabs.count
        let rules = [LinkRule(id: "studio.example", target: .space(UUID()))]
        try #require(await directory.save(directory.listings.filter { $0.id != studio.id }, removing: studio.id))
        await browser.root.linkRules.replace(rules)
        #expect(await stage.place(try web("studio.example")) == .refused)
        #expect(browser.space.id == first && browser.tabs.session.tabs.count == count)
    }

    @Test func `A link leaves private browsing for the space it covered`() async throws {
        try await open()
        let studio = try await addStudio()
        browser.select(studio.id)
        try await settle()
        browser.select(try #require(browser.spaces.last).id)
        try await settle()
        try #require(browser.space.isPrivate && browser.ordinarySpace.id == studio.id)
        #expect(await stage.place(try web("nests.example")) == .later)
        #expect(browser.space.id == studio.id && browser.secret != nil)
    }

    @Test func `A link that would end a call asks first`() async throws {
        try await open(["birds.example"])
        let studio = try await addStudio()
        let page = try #require(browser.tab.page)
        let device = try #require(
            DeviceRequest(
                location: page.location, origin: "birds.example", frame: "birds.example", embedded: false,
                resource: .camera))
        try #require(page.beginCall(device))
        #expect(await stage.place(try web("studio.example")) == .call(TouchSpace(studio)))
        #expect(page.hasCall && !browser.space.isPrivate && browser.space.id != studio.id)
        // A link without a rule stays in this space, so the call can go on.
        #expect(await stage.place(try web("nests.example")) == .here)
        #expect(await stage.place(try web("studio.example"), endingCalls: true) == .later)
        #expect(!page.hasCall && browser.space.id == studio.id)
    }

    /// Everything above the address has its own line, so nothing covers the way to end a call.
    @Test(arguments: [false, true])
    func `The notice stands above calls, and a download above both`(isMac: Bool) async throws {
        try await open(["birds.example"])
        if isMac {
            stage.window = BarGeometry(size: CGSize(width: 1024, height: 1366), insets: EdgeInsets())
            stage.settings.layoutStyle = .mac
            try #require(stage.isMac)
        }
        let free = stage.noticePlace, download = stage.downloadPlace.middle.y
        #expect(free.maxY == stage.callPlace.maxY)
        #expect(free.minY >= stage.window.insets.top)
        let page = try #require(browser.tab.page)
        let device = try #require(
            DeviceRequest(
                location: page.location, origin: "birds.example", frame: "birds.example", embedded: false,
                resource: .microphone))
        try #require(page.beginCall(device))
        #expect(stage.noticePlace.maxY == free.maxY - 52)
        #expect(stage.noticePlace.minY == free.minY)
        stage.noticeHeight = 100
        #expect(stage.downloadPlace.middle.y == download - 52 - 108)
        page.hidesCall = true
        #expect(stage.noticePlace == free)
        #expect(stage.downloadPlace.middle.y == download - 108)
        stage.noticeHeight = 0
        #expect(stage.downloadPlace.middle.y == download)
        // Only the Mac style shows short messages beside the address.
        stage.toast = "Copied"
        #expect(stage.noticePlace.maxY == free.maxY - (isMac ? 56 : 0))
    }

    @Test func `A question holds links and Home Screen choices`() async throws {
        try await open(["birds.example"])
        #expect(!stage.holdsLinks && stage.acceptsHomeAction)
        stage.isClosingAll = true
        #expect(stage.holdsLinks && !stage.acceptsHomeAction)
        #expect(await stage.place(try web("nests.example")) == .later)
        stage.isClosingAll = false
        stage.ask(true)
        #expect(stage.holdsLinks && !stage.acceptsHomeAction)
        stage.ask(false)
        let links = IncomingLinks()
        stage.sheet = .settings
        stage.open(try web("nests.example"), from: links)
        #expect(stage.sheet == nil && !links.rejected && browser.list.count == 2)
    }

    @Test func `Closing all tabs counts only for the tabs it asked about`() async throws {
        try await open(["birds.example", "nests.example"])
        let first = browser.tabs, studio = try await addStudio()
        stage.isClosingAll = true
        browser.select(studio.id)
        #expect(!stage.isClosingAll)
        stage.closeAll(of: first)
        #expect(first.session.tabs.count == 2)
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
        while browser.tabs.session.tabs.count < 1000 {
            _ = try #require(browser.tabs.openTab(address, selecting: false))
        }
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
        stage.closeAll(of: browser.tabs)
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

    @Test func `Reviewing a local file keeps links and shortcuts waiting for that file`() async throws {
        try await open()
        let file = try #require(LocalHTML(URL(filePath: "/tmp/Example.html")))
        try #require(browser.tabs.openFile(file) { _ in })
        let tab = browser.tab, page = try #require(tab.file)
        #expect(!stage.isAsking(tab))
        page.reviewing = true
        #expect(stage.isAsking(tab) && stage.holdsLinks && !stage.acceptsHomeAction)
        #expect(stage.commandTarget == nil)
        stage.perform(.newTab)
        #expect(browser.tab === tab)
        page.reviewing = false
        #expect(!stage.isAsking(tab) && !stage.holdsLinks && stage.commandTarget === stage)
    }

    @Test(arguments: [true, false])
    func `Tall sidebar questions fit above the keyboard after resizing`(sidebar: Bool) async throws {
        _ = try await openSidebar()
        stage.isSidebarShown = sidebar
        stage.window.size.height = 560
        stage.window.insets = EdgeInsets(top: 20, leading: 0, bottom: 30, trailing: 0)
        stage.cardHeight = 900
        for keyboard: CGFloat in [0, 240] {
            stage.keyboard = keyboard
            let question = stage.macFrame(of: .question)
            #expect(question.center.y - question.size.height / 2 >= stage.pageWindow.insets.top)
            #expect(question.center.y + question.size.height / 2 <= 560 - max(30, keyboard))
            #expect(question.size.height > 100)
        }
    }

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

    // MARK: Pinned sites on pages

    @Test(arguments: [false, true])
    func pinReplacesStart(closed: Bool) async throws {
        try await open(["birds.example", "nests.example"])
        let pin = browser.list[0], other = browser.tab
        browser.tabs.togglePin(pin.id)
        if closed { browser.close(pin) }
        stage.newTab(from: .zero)
        let start = browser.tab
        try #require(start.isBlank)
        stage.openPin(UUID(), from: .zero)
        #expect(browser.tab === start)
        stage.openPin(pin.id, from: .zero)
        #expect(browser.tab === pin && browser.list.count == 2)
        #expect(start.record == nil && browser.list.contains { $0 === other })
        try #require(pin.canGoBack)
        stage.goBack(from: .zero)
        #expect(browser.tab.isBlank && browser.list.filter(\.isBlank).count == 1)
    }

    @Test func addressReplacesStart() async throws {
        try await open()
        let start = browser.tab
        let address = try #require(AddressInput.destination("birds.example"))
        stage.newTab(address, from: .zero)
        #expect(browser.tab === start && browser.list.count == 1)
        #expect(browser.tab.address == address)
        stage.newTab(address, from: .zero)
        #expect(browser.tab !== start && browser.list.count == 2)
    }

    /// Three sites on a shelf with room for two, so the last one is on a second page.
    private func openShelf() async throws -> [ShelfPin] {
        try await open(["birds.example", "nests.example", "eggs.example"])
        for tab in browser.list { browser.tabs.togglePin(tab.id) }
        stage.shelf.place = TouchShelf.Place(
            frame: CGRect(x: 100, y: 300, width: 168, height: 98), metrics: .touch, rows: 1)
        let pins = stage.pins
        try #require(pins.count == 3 && stage.restLayout.pages == 2)
        return pins
    }

    private func finger(from start: CGPoint, to point: CGPoint, velocity: CGSize = .zero) -> Finger {
        Finger(start: start, location: point, velocity: velocity)
    }

    @Test func `A quick push turns the page and a slow slide chooses a site`() async throws {
        let pins = try await openShelf(), rest = stage.restLayout, front = browser.tab
        let first = try #require(rest.center(of: pins[0].id)), second = try #require(rest.center(of: pins[1].id))
        // Fast to the left: the next page, and nothing opens.
        stage.shelfMoved(finger(from: second, to: second))
        stage.shelfMoved(finger(from: second, to: first))
        stage.shelfUp(finger(from: second, to: first, velocity: CGSize(width: -1200, height: 40)))
        #expect(stage.restLayout.page == 1 && stage.restLayout.pins == [pins[2].id])
        #expect(browser.tab === front && stage.shelf.held == nil)
        // A finger that rests for a moment at the end of a quick push still pushed.
        #expect(Finger(start: second, location: first, velocity: .zero, held: 0.1).push < -Feel.shelfPush)
        #expect(abs(Finger(start: second, location: first, velocity: .zero, held: 0.8).push) < Feel.shelfPush)
        // There is no third page. Fast to the right goes back.
        #expect(!stage.turnShelf(by: 1))
        let third = try #require(stage.restLayout.center(of: pins[2].id))
        let right = CGPoint(x: third.x + 60, y: third.y)
        stage.shelfMoved(finger(from: third, to: third))
        stage.shelfMoved(finger(from: third, to: right))
        stage.shelfUp(finger(from: third, to: right, velocity: CGSize(width: 1200, height: 0)))
        #expect(stage.restLayout.page == 0)
        // The same way without the speed opens the site under the finger.
        stage.shelfMoved(finger(from: second, to: second))
        stage.shelfMoved(finger(from: second, to: first))
        #expect(stage.shelf.held?.pin == pins[0].id)
        stage.shelfUp(finger(from: second, to: first, velocity: CGSize(width: -90, height: 0)))
        #expect(browser.tab.id == pins[0].id && stage.restLayout.page == 0)
    }

    @Test func `A moved site rests at the side to reach the next page`() async throws {
        let pins = try await openShelf(), rest = stage.restLayout
        let start = try #require(rest.center(of: pins[0].id)), side = CGPoint(x: rest.plate.maxX - 4, y: start.y)
        stage.shelfMoved(finger(from: start, to: start))
        stage.shelf.held?.isEditing = true
        stage.shelfMoved(finger(from: start, to: side))
        try #require(stage.shelf.held?.mode == .moving && stage.restLayout.page == 0)
        let limit = ContinuousClock.now + .seconds(5)
        while stage.restLayout.page == 0, .now < limit { try await Task.sleep(for: .milliseconds(20)) }
        #expect(stage.restLayout.page == 1 && stage.shelf.held?.slot == 2)
        stage.shelfUp(finger(from: start, to: side))
        #expect(stage.pins.map(\.id) == [pins[1].id, pins[2].id, pins[0].id])
        #expect(stage.shelf.turning == nil)
    }

    /// VoiceOver once offered an editor whose Save did nothing.
    @Test func `A pin that can’t be saved offers no editor`() async throws {
        let pins = try await openShelf()
        #expect(!pins.contains { !$0.editable })
        stage.editPin(pins[0])
        #expect(stage.card == .pin(pins[0].id))
        stage.closeCard()
        stage.editPin(ShelfPin(id: pins[0].id, title: nil, site: "birds.example", image: nil, open: true))
        #expect(stage.card == nil)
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

    @Test func gridCloseRespectsDragAndSpace() async throws {
        try await open(["birds.example", "nests.example"])
        let tab = browser.tab
        stage.openGrid()
        stage.liftedCard = tab.id
        stage.closeFromGrid(tab)
        stage.liftedCard = nil
        stage.closeGrid()
        stage.closeFromGrid(tab)
        #expect(browser.tab === tab && browser.list.count == 2 && browser.closed == nil)

        browser.select(try #require(browser.spaces.last).id)
        try await settle()
        try #require(browser.space.isPrivate)
        stage.openGrid()
        let current = browser.tab, thuds = stage.thuds
        stage.closeFromGrid(tab)
        stage.lockPrivate()
        stage.closeFromGrid(current)
        #expect(stage.thuds == thuds && browser.tab === current && tab.record != nil)
    }

    @Test func gridCloseKeepsTheOtherHalf() async throws {
        try await open(["birds.example", "nests.example"])
        let tabs = browser.list
        try #require(browser.pair(tabs[1], on: .second, with: tabs[0]))
        stage.openGrid()
        stage.closeFromGrid(tabs[0])
        #expect(stage.isGridOpen && browser.pair == nil && browser.tab === tabs[1] && browser.list.count == 1)
        #expect(browser.closed?.tab === tabs[0])
        stage.undoClose(from: .zero)
        #expect(stage.isGridOpen && browser.pair?.first === tabs[0] && browser.pair?.second === tabs[1])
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

    // MARK: The Mac's sidebar on iPad

    /// Opens three tabs in a wide window and says where their rows are.
    private func openSidebar() async throws -> [TouchTab] {
        try await open(["birds.example", "nests.example", "eggs.example"])
        stage.window = BarGeometry(size: CGSize(width: 1024, height: 1366), insets: EdgeInsets())
        stage.settings.layoutStyle = .mac
        try #require(stage.isMac && stage.isSidebarShown)
        return browser.list
    }

    private func measure(_ tabs: [TouchTab]) {
        for (index, tab) in tabs.enumerated() {
            stage.tabs.rowFrames[tab.id] = CGRect(x: 10, y: 200 + CGFloat(index) * 50, width: 220, height: 44)
        }
    }

    @Test func `A tab carried over the sidebar takes its new place`() async throws {
        let tabs = try await openSidebar(), chosen = browser.tab
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        #expect(stage.carry?.tab === tabs[0] && stage.tabs.lifted?.id == tabs[0].id)
        measure(tabs)
        let end = CGPoint(x: 60, y: 342)
        stage.sidebarCarried(tabs[0], to: end)
        #expect(stage.tabs.rowDrop == SidebarDrop(target: tabs[2].id, zone: .after) && stage.carry?.side == nil)
        stage.sidebarDropped(cancelled: false)
        #expect(browser.list.map(\.id) == [tabs[1].id, tabs[2].id, tabs[0].id])
        #expect(browser.tab === chosen && browser.pair == nil)
        #expect(stage.carry == nil && stage.tabs.lifted == nil && !stage.tabs.draggingRow)
    }

    @Test func `A cancelled carry leaves the sidebar as it was`() async throws {
        let tabs = try await openSidebar()
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        measure(tabs)
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 342))
        stage.sidebarDropped(cancelled: true)
        #expect(browser.list.map(\.id) == tabs.map(\.id))
        #expect(stage.carry == nil && stage.tabs.lifted == nil && stage.tabs.rowDrop == nil)
        // A tab that leaves the window ends the same way.
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        stage.sidebarLeft()
        #expect(browser.list.map(\.id) == tabs.map(\.id) && stage.carry == nil && stage.tabs.lifted == nil)
    }

    @Test func `A tab dropped on another row shares the page with it`() async throws {
        let tabs = try await openSidebar()
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        measure(tabs)
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 272))
        #expect(stage.tabs.rowDrop?.zone == .join)
        stage.sidebarDropped(cancelled: false)
        #expect(browser.pair?.contains(tabs[0]) == true && browser.pair?.contains(tabs[1]) == true)
        #expect(stage.carry == nil && stage.tabs.lifted == nil)
    }

    @Test func `A tab from the sidebar opens on the half of the page under the finger`() async throws {
        let tabs = try await openSidebar(), page = stage.pageArea
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        stage.sidebarCarried(tabs[0], to: CGPoint(x: page.minX + 60, y: page.midY))
        #expect(stage.carry?.side == .first)
        stage.sidebarDropped(cancelled: false)
        #expect(browser.pair?.first === tabs[0] && browser.pair?.second === tabs[2])
        #expect(stage.carry == nil && stage.tabs.lifted == nil)
    }

    @Test func `Nothing leaves the sidebar while a card is open`() async throws {
        let tabs = try await openSidebar()
        stage.open(.search)
        #expect(!stage.canLift(tabs[0]))
        stage.sidebarCarried(tabs[0], to: CGPoint(x: 60, y: 222))
        #expect(stage.carry == nil && stage.tabs.lifted == nil)
    }
}
