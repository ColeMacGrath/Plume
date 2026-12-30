import Foundation
import Testing
@testable import Plume

/// Checks spaces, tabs, splits and private browsing on iPhone and iPad without opening a page.
@MainActor struct TouchBrowserTests {
    private let root = WindowSessions()

    /// Opens a window with one tab for each site.
    private func open(_ sites: [String] = []) async throws -> TouchBrowser {
        let browser = TouchBrowser(root)
        _ = await browser.open(nil, last: nil)
        try #require(browser.tabs.ready && browser.tab.isBlank)
        for site in sites { try add(site, to: browser) }
        return browser
    }

    @discardableResult private func add(_ site: String, to browser: TouchBrowser) throws -> TouchTab {
        let address = try #require(AddressInput.destination(site))
        if browser.tab.isBlank, browser.pair == nil {
            try #require(browser.tabs.visitFromStart(address))
        } else {
            try #require(browser.addTab(address))
        }
        // The list learns the address once the page arrives. Nothing loads here, so say that it did.
        browser.tab.page?.location = .web(address, secure: true)
        return browser.tab
    }

    private func sites(_ browser: TouchBrowser) -> [String?] { browser.list.map { $0.record?.address?.authority } }

    // MARK: Tabs

    @Test func `A new window shows one start page`() async throws {
        let browser = try await open()
        #expect(browser.list.count == 1 && browser.index == 0 && browser.last == nil)
        #expect(!browser.tab.canGoBack && !browser.tab.canGoForward && !browser.canSplit(browser.tab))
        browser.close(browser.tab)
        #expect(browser.list.count == 1 && browser.tab.isBlank)
        #expect(browser.closed == nil)
    }

    /// On a slow connection someone can tap the address before the page arrives.
    @Test func `The address names the page that is opening, shown or failed, not the one before`() async throws {
        let browser = try await open()
        let first = try #require(AddressInput.destination("https://birds.example/nest?q=red"))
        let second = try #require(AddressInput.destination("https://shore.example/tide"))
        try #require(browser.tabs.visitFromStart(first))
        let page = try #require(browser.tab.page)
        #expect(browser.tab.address == first && browser.tab.host == "birds.example")
        page.location = .web(first, secure: true)
        #expect(browser.tab.address == first)
        page.retryAddress = second
        #expect(browser.tab.address == first, "Only a failure shows the address to try again")
        page.failure = .unreachable
        #expect(browser.tab.address == second && browser.tab.host == "shore.example")
    }

    @Test func `A closed tab comes back to its place`() async throws {
        let browser = try await open(["birds.example", "nests.example", "eggs.example"])
        let middle = browser.list[1]
        browser.select(middle)
        browser.close(middle)
        #expect(sites(browser) == ["birds.example", "eggs.example"])
        #expect(browser.closed?.wasCurrent == true)
        browser.reopen()
        #expect(sites(browser) == ["birds.example", "nests.example", "eggs.example"])
        #expect(browser.tab.record?.address?.authority == "nests.example")
        browser.close(browser.list[0])
        browser.forgetClosed()
        browser.reopen()
        #expect(browser.list.count == 2)
    }

    /// An iPad can show several windows, and a closed one keeps its tabs.
    @Test func `Windows share their pins and keep their own tabs`() async throws {
        let first = try await open(["birds.example", "nests.example"])
        first.tabs.togglePin(first.list[0].id)
        let second = try await open()
        func pins(_ browser: TouchBrowser) -> [String?] {
            browser.tabs.session.tabs.filter(\.pinned).map { $0.savedAddress?.authority }
        }
        #expect(pins(second) == ["birds.example"] && second.tabs.session.tabs.first?.state == .closed)
        #expect(!second.tabs.session.tabs.contains { $0.address?.authority == "nests.example" })
        try add("eggs.example", to: second)
        second.tabs.togglePin(second.tab.id)
        #expect(pins(first) == ["birds.example", "eggs.example"])
        // The first window closes, the pin goes, and the window comes back with its tabs and without the pin.
        let id = try #require(first.tabs.session.tabs.first { $0.pinned }?.id)
        first.close()
        await root.finishClosing()
        second.tabs.togglePin(id)
        let again = TouchBrowser(root)
        _ = await again.open(nil, last: nil)
        #expect(pins(again) == ["eggs.example"])
        #expect(again.tabs.session.tabs.contains { $0.address?.authority == "nests.example" })
        #expect(again.tabs.session.tabs.first { $0.id == id }?.pinned == false)
    }

    @Test func `Close all tabs keeps every pin and wakes no sleeping tab`() async throws {
        let browser = try await open(["birds.example", "nests.example", "eggs.example"])
        let pins = browser.list.prefix(2)
        for tab in pins { browser.tabs.togglePin(tab.id) }
        let sleeping = browser.list[2]
        browser.addTab()
        browser.closeAll()
        #expect(browser.list.count == 1 && browser.tab.isBlank)
        #expect(sleeping.record == nil)
        let kept = browser.tabs.session.tabs.filter(\.pinned)
        #expect(kept.map { $0.address?.authority } == ["birds.example", "nests.example"])
        #expect(kept.allSatisfy { $0.state == .closed })
        #expect(browser.closed == nil)
    }

    /// The overview hides a sleeping pin, so Close All once left it open.
    @Test func `Close all tabs also closes a sleeping pin`() async throws {
        let earlier = try await open(["birds.example"])
        let id = earlier.tab.id
        earlier.tabs.togglePin(id)
        try add("eggs.example", to: earlier)
        earlier.close()
        await root.finishClosing()
        // The window comes back with another tab in front, so nothing woke the pin.
        let browser = TouchBrowser(root)
        _ = await browser.open(nil, last: nil)
        let pin = browser.handle(id)
        try #require(pin.record?.state == .asleep)
        try #require(!browser.list.contains { $0 === pin })
        browser.closeAll()
        #expect(pin.record?.state == .closed && pin.record?.address?.authority == "birds.example")
        #expect(browser.list.count == 1 && browser.tab.isBlank)
    }

    @Test func `A full space takes no more tabs and can still be emptied`() async throws {
        let browser = try await open(["birds.example"])
        let address = try #require(AddressInput.destination("nests.example"))
        while browser.tabs.session.tabs.count < 1000 {
            _ = try #require(browser.tabs.openTab(address, selecting: false))
        }
        #expect(!browser.addTab() && !browser.addTab(address))
        #expect(browser.tabs.session.tabs.count == 1000)
        // Both once took a minute, because every tab looked through all the others.
        let start = ContinuousClock.now
        #expect(browser.list.count == 1000)
        browser.closeAll()
        #expect(start.duration(to: .now) < .seconds(10))
        #expect(browser.list.count == 1 && browser.tab.isBlank)
    }

    /// Pin once took the first site off the shelf instead of adding the second.
    @Test func `A pinned tab on another site pins that one too`() async throws {
        let browser = try await open(["birds.example"])
        browser.tabs.togglePin(browser.tab.id)
        #expect(browser.tab.isPinned && browser.tab.isPinnedHere)
        #expect(!browser.tabs.pinAnotherSite(browser.tab.id))
        let other = try #require(AddressInput.destination("nests.example"))
        browser.tab.page?.location = .web(other, secure: true)
        try #require(!browser.tab.isPinnedHere)
        #expect(browser.tabs.pinAnotherSite(browser.tab.id))
        let pins = browser.tabs.session.tabs.filter(\.pinned)
        #expect(pins.map { ($0.savedAddress ?? $0.address)?.authority } == ["birds.example", "nests.example"])
    }

    /// A full window once lost the first pin with its name, instead of saying that there is no room.
    @Test(arguments: [999, 1000])
    func `Pin never removes the first site when the window is full`(count: Int) async throws {
        let browser = try await open(["birds.example"])
        let stage = Stage(browser, settings: SettingsModel())
        browser.tabs.togglePin(browser.tab.id)
        let pin = try #require(browser.tab.record)
        #expect(browser.tabs.customize(pin, name: "Birds", artwork: nil))
        let other = try #require(AddressInput.destination("nests.example"))
        while browser.tabs.session.tabs.count < count {
            _ = try #require(browser.tabs.openTab(other, selecting: false))
        }
        browser.tab.page?.location = .web(other, secure: true)
        try #require(!browser.tab.isPinnedHere)
        let before = browser.tab.record
        #expect(browser.tab.canPin == (count < 1000))
        stage.togglePin(browser.tab)
        let pins = browser.tabs.session.tabs.filter(\.pinned)
        if count < 1000 {
            #expect(pins.map { ($0.savedAddress ?? $0.address)?.authority } == ["birds.example", "nests.example"])
            #expect(pins.first?.customName == "Birds")
        } else {
            #expect(browser.tab.record == before && pins.count == 1 && pins.first?.customName == "Birds")
        }
        // Taking the site itself off the shelf always works.
        #expect(count < 1000 || browser.tabs.session.tabs.count == 1000)
    }

    // MARK: Two pages

    @Test func `Two tabs share the window and one card`() async throws {
        let browser = try await open(["birds.example", "nests.example", "eggs.example"])
        let tabs = browser.list
        browser.select(tabs[0])
        #expect(browser.pair(tabs[1], on: .second, with: tabs[0]))
        let pair = try #require(browser.pair)
        #expect(pair.first === tabs[0] && pair.second === tabs[1] && pair.share == 0.5)
        #expect(pair.partner(of: tabs[0]) === tabs[1] && !pair.contains(tabs[2]))
        #expect(browser.cards.map(\.isSplit).sorted { $0 && !$1 } == [true, false])
        #expect(browser.group(of: tabs[1]).count == 2)
        browser.unpair()
        #expect(browser.pair == nil && browser.list.count == 3)
    }

    @Test(arguments: [PaneSide.first, .second])
    func `A closed half comes back beside its partner`(side: PaneSide) async throws {
        let browser = try await open(["birds.example", "nests.example"])
        let tabs = browser.list
        try #require(browser.pair(tabs[1], on: side, with: tabs[0]))
        browser.close(tabs[1])
        #expect(browser.pair == nil && browser.tab === tabs[0])
        #expect(browser.closed?.partner?.side == side)
        browser.reopen()
        #expect(browser.pair?.side(of: tabs[1]) == side)
    }

    @Test func `A waiting half takes the next site and goes away without one`() async throws {
        let browser = try await open(["birds.example"])
        let page = browser.tab
        #expect(browser.halve(on: .first))
        #expect(browser.waitingSide == .second && browser.tab.isBlank)
        #expect(!browser.halve(on: .first))
        browser.ungroup(page)
        #expect(browser.pair == nil && browser.tab === page && browser.list.count == 1)
        // A split in the background separates too.
        let other = try add("nests.example", to: browser)
        try #require(browser.pair(other, on: .second, with: page))
        try add("eggs.example", to: browser)
        try #require(browser.pair == nil && browser.split(of: other) != nil)
        browser.ungroup(other)
        #expect(browser.split(of: page) == nil && browser.list.count == 3)
    }

    /// The pin keeps its own page.
    ///
    /// The second one opens its saved address as an ordinary tab.
    @Test func `A pinned site can stand in both halves`() async throws {
        let browser = try await open(["birds.example"])
        let pin = browser.tab
        browser.tabs.togglePin(pin.id)
        #expect(browser.joining(pin) === pin)
        try #require(browser.halve(on: .first))
        try #require(browser.canJoin(pin))
        let copy = browser.joining(pin)
        #expect(copy !== pin && !copy.isPinned && copy.record?.address == pin.record?.address)
        #expect(browser.tabs.session.tabs.count(where: \.pinned) == 1)
    }

    @Test func `Close all tabs also ends a split`() async throws {
        let browser = try await open(["birds.example", "nests.example"])
        try #require(browser.pair(browser.list[1], on: .second, with: browser.list[0]))
        browser.closeAll()
        #expect(browser.pair == nil && browser.list.count == 1 && browser.tab.isBlank)
    }

    // MARK: Spaces

    /// The strip shows six spaces with Private, so the sixth ordinary one was out of reach on a phone.
    @Test func `The sixth space opens without changing the order, and a new name reaches other windows`() async throws {
        let first = try await open(), second = try await open()
        let added = ["Studio", "Garden", "Harbor", "Forest", "Desert"].enumerated().map { index, name in
            SpaceListing(SpaceDetails(id: UUID(), name: name, position: index + 1, tint: .lagoon))
        }
        try #require(await root.directory.save(root.directory.listings + added, removing: nil))
        let order = root.directory.listings.map(\.id), sixth = try #require(order.last)
        #expect(order.count == 6 && first.spaces.count == 7)
        first.select(sixth)
        #expect(first.space.id == sixth && root.directory.listings.map(\.id) == order)
        second.select(sixth)
        var changed = root.directory.listings
        changed[5].name = "Workshop"
        changed[5].tint = try #require(SpaceTint.allCases.last)
        try #require(await root.directory.save(changed, removing: nil))
        // Each window follows the directory, as its stage does when the list changes.
        for browser in [first, second] {
            browser.refresh()
            #expect(browser.space.name == "Workshop" && browser.space == TouchSpace(changed[5]))
        }
    }

    @Test func `Every space keeps its own tabs`() async throws {
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1))
        let browser = try await open(["birds.example"])
        let first = browser.space.id
        try #require(await root.directory.save(root.directory.listings + [studio], removing: nil))
        #expect(browser.spaces.map(\.id).prefix(2) == [first, studio.id] && browser.spaces.last?.isPrivate == true)
        browser.select(studio.id)
        try await settle { browser.tabs.ready }
        #expect(browser.space.name == "Studio" && browser.tab.isBlank)
        try add("nests.example", to: browser)
        browser.select(first)
        #expect(sites(browser) == ["birds.example"])
        browser.select(studio.id)
        #expect(sites(browser) == ["nests.example"])
        browser.select(UUID())
        #expect(browser.space.id == studio.id)
    }

    /// UIKit lets go of a closed page late, which once made deleting a space fail.
    @Test func `A space with an open page can be deleted`() async throws {
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1))
        let browser = try await open()
        let first = browser.space.id
        let kept = root.directory.listings
        try #require(await root.directory.save(kept + [studio], removing: nil))
        browser.select(studio.id)
        try await settle { browser.tabs.ready }
        // An address that only this device could answer, so nothing leaves it.
        try add("127.0.0.1", to: browser)
        _ = browser.tab.browser?.open()
        browser.select(first)
        await browser.release(studio.id)
        #expect(await root.directory.save(kept, removing: studio.id))
        #expect(!root.directory.failed && root.directory.listings.map(\.id) == kept.map(\.id))
    }

    // MARK: Private browsing

    @Test func `A private shortcut opens a blank tab beside an earlier private page`() async throws {
        let browser = try await open(["birds.example"])
        let ordinary = browser.tab
        try #require(browser.newPrivateTab())
        try await settle { browser.tabs.ready }
        #expect(browser.list.count == 1 && browser.tab.isBlank)
        let previous = try add("nests.example", to: browser)
        browser.leavePrivate()
        try #require(browser.newPrivateTab())
        #expect(browser.space.isPrivate && browser.tab.isBlank)
        #expect(browser.list.count == 2 && browser.list.contains { $0 === previous })
        browser.endPrivate()
        #expect(browser.tab === ordinary)
    }

    @Test func `Closing the last private tab ends private browsing`() async throws {
        let browser = try await open(["birds.example"])
        let ordinary = browser.space.id, secret = try #require(browser.spaces.last).id
        browser.select(secret)
        try await settle { browser.tabs.ready }
        let tabs = browser.tabs
        #expect(browser.space.isPrivate && browser.secret != nil && tabs.isPrivate && !tabs.allowsPictures)
        try add("nests.example", to: browser)
        // Leaving only covers it.
        browser.leavePrivate()
        #expect(browser.space.id == ordinary && browser.secret != nil)
        browser.select(secret)
        #expect(browser.tabs === tabs && sites(browser) == ["nests.example"])
        browser.close(browser.tab)
        #expect(browser.secret == nil && browser.space.id == ordinary && browser.closed == nil)
        #expect(sites(browser) == ["birds.example"])
        browser.select(secret)
        try await settle { browser.tabs.ready }
        #expect(browser.tabs !== tabs && browser.tab.isBlank)
        browser.closeAll()
        #expect(browser.secret == nil && !browser.space.isPrivate)
    }

    /// A deletion refuses other changes of spaces while it runs.
    @Test func `Private browsing ends completely while the directory is busy`() async throws {
        let browser = try await open(["birds.example"])
        let directory = root.directory, ordinary = browser.space.id
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1, tint: .iris))
        let kept = directory.listings
        try #require(await directory.save(kept + [studio], removing: nil))
        browser.select(try #require(browser.spaces.last).id)
        try await settle { browser.tabs.ready }
        let deletion = Task { await directory.save(kept, removing: studio.id) }
        try await settle { directory.busy }
        browser.endPrivate()
        #expect(directory.busy)
        #expect(browser.secret == nil && !browser.space.isPrivate && browser.space.id == ordinary)
        #expect(browser.tabs.ready && sites(browser) == ["birds.example"])
        #expect(await deletion.value)
    }

    @Test func `Nothing of an ended private session stays in memory`() async throws {
        let browser = try await open(["birds.example"])
        weak var tabs: TabsModel?
        weak var page: PageNavigation?
        browser.select(try #require(browser.spaces.last).id)
        try await settle { browser.tabs.ready }
        for site in ["nests.example", "eggs.example"] { try add(site, to: browser) }
        tabs = browser.tabs
        page = browser.tab.page
        #expect(browser.list.count == 2 && tabs != nil && page != nil)
        browser.endPrivate()
        try await settle { tabs == nil && page == nil }
    }

    @Test func `Private tabs never reach the saved window`() async throws {
        let browser = try await open(["birds.example"])
        browser.select(try #require(browser.spaces.last).id)
        try await settle { browser.tabs.ready }
        try add("secret.example", to: browser)
        browser.close()
        await root.prepareToQuit()
        let next = TouchBrowser(root)
        _ = await next.open(nil, last: nil)
        #expect(!next.space.isPrivate && next.secret == nil)
        #expect(!sites(next).contains("secret.example"))
        let library = root.previewLibrary
        #expect(try await library.store.search("", in: .history, space: library.space, limit: 10).isEmpty)
    }

    // MARK: A page that never opened

    @Test func `A tab whose first page never opened takes another address`() async throws {
        let first = try #require(AddressInput.destination("birds.example"))
        let second = try #require(AddressInput.destination("nests.example"))
        var requests: [String?] = []
        var engines: [FakePage] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            requests.append(request.address?.authority)
            let engine = FakePage()
            engines.append(engine)
            let page = BrowserModel(engine: engine, restoration: request)
            _ = page.open()
            return page
        }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        #expect(!tabs.startOver(with: first))
        try #require(tabs.visitFromStart(first))
        // It still loads, and then opens. Neither is a failure.
        #expect(!tabs.startOver(with: second))
        engines.last?.report?(false)
        let id = tabs.session.selection
        #expect((tabs.current as? BrowserModel)?.phase == .failed)
        #expect(tabs.startOver(with: second))
        #expect(requests == ["birds.example", "nests.example"])
        #expect(tabs.session.tabs.count == 1 && tabs.session.selection == id)
        engines.last?.report?(true)
        #expect((tabs.current as? BrowserModel)?.phase == .ready)
        #expect(!tabs.startOver(with: first))
    }

    // MARK: A copied address

    /// The same checks as a typed address, but never a search.
    ///
    /// A copied password can't reach a search engine.
    @Test(arguments: [
        "correct horse battery staple", "hunter2", "javascript:alert(1)", "file:///etc/hosts",
        "data:text/html,hello", "", "mailto:robin@example.com", "birds.example\u{0}", "//birds.example",
    ])
    func `Copied text that isn’t a website opens nothing`(text: String) {
        #expect(AddressInput.destination(text, search: { _ in nil }) == nil)
    }

    @Test func `A copied website opens over HTTPS, and a public one never without it`() throws {
        let bare = try #require(AddressInput.destination("birds.example/a", search: { _ in nil }))
        #expect(bare.url.absoluteString == "https://birds.example/a")
        // Only a device on the own network gets the question about HTTP.
        let plain = AddressInput.destination("http://birds.example", search: { _ in nil })
        #expect(plain?.url.scheme != "http" && plain?.upgrade == nil)
        let router = try #require(AddressInput.destination("http://192.168.8.1/", search: { _ in nil }))
        #expect(router.upgrade != nil)
    }
}
