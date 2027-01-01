import CoreGraphics
import Foundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Verifies the lifetime and persistence of one window without external websites.
@MainActor struct TabsTests {
    #if !PLUME_STORE
        /// Only the chosen ordinary window can exchange a verified, unedited destination.
        @Test(arguments: EngineKind.allCases, [false, true])
        func switchSelectedEngine(from original: EngineKind, changedWhileLoading: Bool) async throws {
            let storage = WebKitStorage()
            let choice = storage.engines
            let address = try #require(AddressInput.destination("https://herons.example/nest#notes"))
            var requests: [PageRestoration] = []
            let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { request in
                requests.append(request)
                let engine = FakePage()
                engine.status.engine = request.engine ?? original
                engine.status.privacyStore = storage
                let page = BrowserModel(engine: engine, restoration: request)
                _ = page.open()
                engine.report?(true)
                return page
            }
            await tabs.restore(UUID())
            defer { tabs.shutdown() }
            try #require(tabs.visitFromStart(address))
            let id = tabs.session.selection
            let page = try #require(tabs.current as? BrowserModel)
            page.navigation.location = .web(address, secure: true)
            choice.standard = original.other
            choice.set(original, for: address.authority)
            await page.followDefault(choice) { true }
            choice.set(nil, for: address.authority)
            await page.followDefault(choice) { false }
            await page.followDefault(WebKitStorage().engines) { true }
            page.navigation.location = .web(address, secure: false)
            await page.followDefault(choice) { true }
            page.navigation.location = .web(address, secure: true)
            page.navigation.microphone = true
            await page.followDefault(choice) { true }
            page.navigation.microphone = false
            page.draft = "unsent"
            await page.followDefault(choice) { true }
            page.draft = ""
            page.navigation.progress = 0.5
            await page.followDefault(choice) { true }
            page.navigation.progress = 0.9
            page.navigation.progress = nil
            #expect(requests.count == 1)
            #expect(tabs.current as? BrowserModel === page)
            if changedWhileLoading {
                page.perform(.reload)
                page.perform(.reload)
                let limit = ContinuousClock.now + .seconds(1)
                while tabs.current as? BrowserModel === page, .now < limit {
                    try await Task.sleep(for: .milliseconds(10))
                }
            } else {
                await page.followDefault(choice) { true }
            }
            #expect(requests.count == 2)
            #expect(requests.last?.address == address)
            #expect(requests.last?.engine == original.other)
            #expect(tabs.session.selection == id)
            #expect(tabs.current?.navigation.engine == original.other)
            #expect(page.phase == .loading)
            #expect(page.navigation.location == .empty)
        }

        /// A deferred choice cannot override a later decision or escape its own tab.
        @Test(arguments: [
            "site", "reversed", "space", "selection", "capture", "draft", "insecure", "callback", "navigation",
        ])
        func deferredEngineSafety(_ change: String) async throws {
            let storage = WebKitStorage()
            let other = WebKitStorage()
            let choice = storage.engines
            let address = try #require(AddressInput.destination("herons.example"))
            let engine = FakePage()
            let page = BrowserModel(engine: engine)
            defer { page.close() }
            _ = page.open()
            engine.perform(.visit(address))
            let navigation = page.navigation
            navigation.privacyStore = storage
            navigation.location = .web(address, secure: true)
            navigation.replacePage = { _ in Issue.record("Unexpected engine switch") }
            navigation.progress = 0.6
            choice.standard = .chromium
            await page.followDefault(choice) { change != "selection" || navigation.isLoading }
            navigation.progress = nil
            switch change {
            case "site": choice.set(.webKit, for: address.authority)
            case "reversed": choice.standard = .webKit
            case "space":
                other.engines.standard = .chromium
                navigation.privacyStore = other
            case "selection": break
            case "capture": navigation.microphone = true
            case "draft": page.draft = "unsent"
            case "insecure": navigation.location = .web(address, secure: false)
            case "callback": navigation.finishAuthentication = { _ in false }
            case "navigation":
                navigation.progress = 0.2
                navigation.progress = nil
            default: Issue.record("Unknown scenario")
            }
            page.perform(.reload)
            // A normal FakePage reload restores the original history entry without transport evidence.
            #expect(navigation.location == .web(address, secure: false))
        }
    #endif

    #if os(macOS)
        /// Replacing an address before its page appears starts the same tab over, and nothing else may use that path.
        @Test(arguments: ["first", "ready", "preview", "passive", "callback", "failed", "other"])
        func `An opening tab takes a new address only from its own visible window`(_ change: String) async throws {
            let first = try #require(AddressInput.destination("birds.example"))
            let next = try #require(AddressInput.destination("https://shore.example/path"))
            var loads: [WebAddress?] = []
            var engines: [FakePage] = []
            let tabs = TabsModel(store: nil, usesStartPage: true) { request in
                loads.append(request.address)
                let engine = FakePage()
                engines.append(engine)
                return BrowserModel(engine: engine, restoration: request)
            }
            defer { tabs.shutdown() }
            await tabs.restore(UUID())
            try #require(tabs.visitFromStart(first))
            let id = try #require(tabs.selected?.id)
            let page = try #require(tabs.current as? BrowserModel)
            _ = page.open()
            try #require(page.phase == .loading)
            switch change {
            case "ready": engines[0].report?(true)
            case "preview": page.navigation.previewOnly = true
            case "passive": page.navigation.passive = true
            case "callback":
                let request = "https://birds.example/authorize?response_type=code&state=sample_state_12345"
                let redirect = "&redirect_uri=sample-app%3A%2F%2Fauth%2Fcallback"
                let address = try #require(URL(string: request + redirect).flatMap(WebAddress.init))
                page.navigation.externalCallback = ExternalAppCallback(address)
                try #require(page.navigation.externalCallback != nil)
            case "failed": engines[0].report?(false)
            case "other": tabs.add()
            default: break
            }
            let accepted = page.submit(next.url.absoluteString)
            if change == "first" {
                #expect(accepted)
                #expect(loads == [first, next])
                #expect(tabs.selected?.id == id && tabs.session.tabs.count == 1)
                let current = try #require(tabs.current as? BrowserModel)
                #expect(current !== page && current.phase == .loading)
                _ = current.open()
                #expect(current.openingAddress == next)
                // The closed page can’t replace the tab again.
                #expect(!page.submit(first.url.absoluteString))
                #expect(loads.count == 2)
            } else {
                #expect(accepted == (change == "ready"))
                #expect(!loads.contains(next))
            }
        }
    #endif

    @Test func `Show Start Page reuses a blank while an uncommitted document stays open`() async throws {
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let address = try #require(AddressInput.destination("garden.example"))
        try #require(tabs.visitFromStart(address))
        let page = try #require(tabs.current as? FakeTabPage)
        let pageID = try #require(tabs.session.selection)
        #expect(tabs.selected?.address == nil)
        try #require(tabs.showStartPage())
        let blank = try #require(tabs.session.selection)
        #expect(blank != pageID)
        #expect(tabs.current == nil)
        #expect(tabs.session.tabs.count == 2)
        tabs.select(pageID)
        #expect(tabs.current as? FakeTabPage === page)
        try #require(tabs.showStartPage())
        #expect(tabs.session.selection == blank)
        #expect(tabs.session.tabs.count == 2)
        try #require(tabs.showStartPage())
        #expect(tabs.session.tabs.count == 2)
    }

    @Test(arguments: EngineKind.allCases)
    func proxyRetryFromShelf(engine: EngineKind) async throws {
        var loads: [PageRestoration] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request)
            return FakeTabPage()
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let address = try #require(AddressInput.destination("https://birds.example/flock?q=tide"))
        try #require(tabs.visitFromStart(address))
        let page = try #require(tabs.current?.navigation)
        page.engine = engine
        page.failure = .proxyBlocked
        page.retryAddress = address
        #expect(tabs.selected?.address == nil)
        tabs.retrySelected()
        #expect(loads.count == 2)
        #expect(loads.last?.address == address)
        #expect(loads.last?.engine == engine)
        #expect(tabs.current?.navigation.recordInitialVisit == true)
        #expect(tabs.selected?.address == nil)
    }

    /// A first failure keeps the original HTTPS request in memory until explicit retry.
    #if !PLUME_STORE
        @Test(arguments: [PageFailure.unreachable, .terminated, .unavailable, .certificate])
        func chromiumRetryFromShelf(reason: PageFailure) async throws {
            var loads: [PageRestoration] = []
            let tabs = TabsModel(store: nil, usesStartPage: true) { request in
                loads.append(request)
                return FakeTabPage()
            }
            defer { tabs.shutdown() }
            await tabs.restore(UUID())
            let address = try #require(AddressInput.destination("https://coast.example/path"))
            try #require(tabs.visitFromStart(address))
            let page = try #require(tabs.current?.navigation)
            page.engine = .chromium
            page.failure = reason
            page.retryAddress = address
            #expect(loads.count == 1)
            tabs.retrySelected()
            if reason == .certificate {
                #expect(loads.count == 1)
            } else {
                #expect(loads.count == 2)
                #expect(loads.last?.address == address && loads.last?.engine == .chromium)
                #expect(tabs.current?.navigation.recordInitialVisit == true)
            }
            #expect(tabs.selected?.address == nil)
        }
    #endif

    @Test(arguments: [true, false, nil])
    func `Opening a stopped page again keeps its tab, or leaves it stopped`(hardens: Bool?) async throws {
        var loads: [PageRestoration] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request)
            let page = BrowserModel(engine: FakePage(), restoration: request)
            _ = page.open()
            return page
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let address = try #require(AddressInput.destination("https://coast.example/path"))
        try #require(tabs.visitFromStart(address))
        let id = tabs.session.selection, page = try #require(tabs.current as? BrowserModel)
        page.navigation.failure = .terminated
        page.navigation.stop = PageStop(address: address, harden: hardens.map { result in { result } })
        try #require(page.canReopen)
        page.reopen(hardens == nil ? .retry : .harden)
        #expect(tabs.session.selection == id && tabs.session.tabs.count == 1)
        guard hardens != false else {
            #expect(loads.count == 1 && page.navigation.failure == .terminated)
            return
        }
        #expect(loads.count == 2 && loads.last?.address == address)
        let next = try #require(tabs.current as? BrowserModel)
        #expect(next !== page && next.navigation.isReopened)
        next.navigation.failure = .terminated
        next.navigation.stop = PageStop(address: address, isRepeated: true)
        #expect(!next.canReopen)
        next.reopen(.retry)
        #expect(loads.count == 2)
    }

    @Test func `The start page of a server opens when the first page of a tab was missing`() async throws {
        var loads: [PageRestoration] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request)
            let page = BrowserModel(engine: FakePage(), restoration: request)
            _ = page.open()
            return page
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let missing = try #require(AddressInput.destination("coast.example/missing"))
        let home = try #require(AddressInput.destination("coast.example/"))
        try #require(tabs.visitFromStart(missing))
        let page = try #require(tabs.current as? BrowserModel)
        page.navigation.failure = .notFound
        page.navigation.missingSite = home
        page.openSite(home)
        #expect(loads.map(\.address?.url.path) == ["/missing", "/"])
    }

    @Test func `Resting tabs come back without loading any of them`() async throws {
        let store = FakeTabStore(), window = UUID()
        let tab = Tab(address: AddressInput.destination("https://coast.example/path"))
        try await store.save(TabSession(tabs: [tab], selection: tab.id), for: window)
        var loads = 0
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in
            loads += 1; return FakeTabPage()
        }
        defer { tabs.shutdown() }
        await tabs.restore(window, resting: true)
        #expect(loads == 0 && tabs.session.selection == nil && tabs.session.tabs.map(\.id) == [tab.id])
        tabs.select(tab.id)
        #expect(loads == 1)
    }

    @Test func pinHomeSurvivesNavigation() async throws {
        let store = FakeTabStore()
        let window = UUID()
        var loads: [WebAddress?] = []
        let tabs = TabsModel(store: store, usesStartPage: true) { restoration in
            loads.append(restoration.address)
            return FakeTabPage()
        }
        await tabs.restore(window)
        defer { tabs.shutdown() }
        let home = try #require(AddressInput.destination("garden.example/saved"))
        let next = try #require(AddressInput.destination("garden.example/other"))
        let away = try #require(AddressInput.destination("store.example/cart"))
        try #require(tabs.visitFromStart(home))
        let id = try #require(tabs.selected?.id)
        tabs.current?.navigation.location = .web(home, secure: true)
        tabs.decoration(for: id).rename("My garden")
        tabs.togglePin()
        #expect(tabs.selected?.pinTitle == "My garden")
        tabs.decoration(for: id).rename("New live title")
        #expect(tabs.selected?.pinTitle == "My garden")
        tabs.current?.navigation.location = .web(next, secure: true)
        tabs.current?.navigation.location = .web(away, secure: true)
        tabs.decoration(for: id).rename("Cart")
        try #require(tabs.selected?.address == away)
        await tabs.flush()
        let saved = try #require(try await store.load(window)?.tabs.first)
        #expect(saved.address == home)
        #expect(saved.pinTitle == "My garden")
        let exported = try JSONEncoder().encode(SavedTabs(tabs.session))
        #expect(try SavedTabs.restore(exported).tabs.first?.pinTitle == nil)
        #expect(tabs.showPins(tabs.sharedPins))
        #expect(tabs.selected?.address == away)
        tabs.close(id)
        #expect(tabs.decoration(for: id).title == nil)
        #expect(tabs.session.tabs.first?.address == home)
        #expect(tabs.session.tabs.first?.pinTitle == "My garden")
        tabs.select(id)
        #expect(tabs.selected?.pinTitle == "My garden")
        #expect(loads == [home, home])
        tabs.current?.navigation.location = .web(next, secure: true)
        tabs.togglePin()
        #expect(tabs.selected?.pinTitle == nil)
        tabs.decoration(for: id).rename("Another garden")
        tabs.togglePin()
        tabs.current?.navigation.location = .web(away, secure: true)
        #expect(tabs.retainPinsOnClose())
        #expect(tabs.session.tabs.first?.address == next)
        #expect(tabs.session.tabs.first?.pinTitle == "Another garden")
    }

    @Test func receivedPinKeepsItsOriginalSiteName() async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let home = try #require(AddressInput.destination("birds.example/nest"))
        let other = try #require(AddressInput.destination("store.example/cart"))
        let pin = Tab(address: home, pinned: true, state: .closed)
        #expect(tabs.showPins([pin]))
        #expect(tabs.session.tabs.first?.pinCaption == "Birds")
        tabs.select(pin.id)
        tabs.current?.navigation.location = .web(other, secure: true)
        tabs.decoration(for: pin.id).rename("Cart")
        try #require(tabs.selected?.address == other)
        #expect(tabs.selected?.pinCaption == "Birds")
        tabs.close(pin.id)
        #expect(tabs.session.tabs.first?.address == home)
        #expect(tabs.session.tabs.first?.pinCaption == "Birds")
    }

    @Test func pinCaptionBoundaries() throws {
        let text = String(repeating: "a", count: 100)
        #expect(ShortName.clean(text) == String(text.prefix(64)))
        #expect(ShortName.clean("  Birds\n\u{202E}  ") == "Birds")
        #expect(ShortName.clean("\n ") == nil)
        let home = try #require(AddressInput.destination("garden.example/"))
        let tab = Tab(address: home, pinTitle: "Ordinary")
        let ordinary = TabSession(tabs: [tab], selection: tab.id)
        let bytes = try JSONEncoder().encode(SavedTabs(ordinary, includingIcons: true))
        #expect(try SavedTabs.restore(bytes).tabs.first?.pinTitle == nil)
    }

    @Test(arguments: [false, true])
    func `Temporary card requests reject private, edited and replaced documents`(privateWindow: Bool) async throws {
        let store = privateWindow ? nil : FakeTabStore()
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let page = try #require(tabs.current)
        let site = try #require(AddressInput.destination("birds.example"))
        page.navigation.location = .web(site, secure: true)
        page.navigation.runningScripts = true
        let tab = try #require(tabs.selected)
        var requests = 0
        page.navigation.tabPicture = { inspectComponents in
            #expect(inspectComponents)
            requests += 1
            return .fixture
        }
        let id = page.navigation.searchIdentity
        let result = await tabs.picture(tab, token: id)
        #expect((result == nil) == privateWindow)
        #expect(requests == (privateWindow ? 0 : 1))
        page.draft = "edited"
        #expect(tabs.pictureToken(tab) == nil)
        page.draft = ""
        page.navigation.camera = true
        #expect(tabs.pictureToken(tab) == nil)
        page.navigation.camera = false
        page.navigation.microphone = true
        #expect(tabs.pictureToken(tab) == nil)
        page.navigation.microphone = false
        page.navigation.previewOnly = true
        #expect(tabs.pictureToken(tab) == nil)
        page.navigation.previewOnly = false
        page.navigation.finishAuthentication = { _ in false }
        #expect(tabs.pictureToken(tab) == nil)
        page.navigation.finishAuthentication = nil
        page.navigation.tabPicture = { [weak page] _ in
            page?.navigation.replacedDocument()
            return .fixture
        }
        #expect(await tabs.picture(tab, token: id) == nil)
        page.navigation.location = .web(site, secure: false)
        #expect(tabs.pictureToken(tab) == nil)
    }

    @Test func `A background picture remains available to the hovered row until it is selected`() async throws {
        let site = try #require(AddressInput.destination("picture.example/"))
        let store = FakeTabStore()
        let id = UUID()
        let preview = Tab(address: site, state: .asleep)
        let second = Tab()
        try await store.save(TabSession(tabs: [preview, second], selection: second.id), for: id)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(id)
        tabs.select(preview.id)
        let page = try #require(tabs.current)
        page.navigation.location = .web(site, secure: true)
        page.navigation.tabPicture = { _ in .fixture }
        tabs.select(second.id)
        let hover = try #require(tabs.hoverTab(preview.id))
        let token = try #require(tabs.pictureToken(hover))
        #expect(await tabs.picture(hover, token: token, sidebar: true) != nil)
        tabs.select(preview.id)
        #expect(await tabs.picture(hover, token: token, sidebar: true) == nil)
    }

    @Test func `The overview only includes a pin while its page is open`() async throws {
        let window = UUID()
        let saved = try #require(AddressInput.destination("coast.example"))
        let reef = try #require(AddressInput.destination("reef.example"))
        let closed = Tab(address: reef, pinned: true, state: .closed)
        let dormant = Tab(address: saved, pinned: true, state: .asleep)
        let article = Tab(state: .asleep)
        let other = Tab(state: .asleep)
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: [closed, dormant, article, other], selection: article.id), for: window)
        let model = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(window)
        #expect(model.overviewTabs.map(\.id) == [article.id, other.id])
        model.select(dormant.id)
        #expect(model.overviewTabs.map(\.id) == [dormant.id, article.id, other.id])
        model.closeSelected()
        #expect(model.overviewTabs.map(\.id) == [article.id, other.id])
    }

    @Test func `Numbers count open pins and sleeping tabs but skip closed pins even beyond nine`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        let pin = Tab(pinned: true, state: .closed)
        let openPin = Tab(pinned: true, state: .asleep)
        let others = (1...11).map { _ in Tab(state: .asleep) }
        let open = [openPin] + others
        try await store.save(TabSession(tabs: [pin] + open, selection: openPin.id), for: window)
        let model = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(window)
        #expect(model.openTabs.map(\.id) == open.map(\.id))
        #expect(
            (0..<open.count).map { TabsModel.openTabShortcut(at: $0, count: open.count) } == [
                1, 2, 3, 4, 5, 6, 7, 8, nil, nil, nil, 9,
            ])
        #expect(TabsModel.openTabShortcut(at: 2, count: 3) == 3)
        for number in 1...8 {
            model.selectOpenTab(number)
            #expect(model.session.selection == open[number - 1].id)
        }
        model.selectOpenTab(9)
        #expect(model.session.selection == open.last?.id)
        for invalid in [0, 10, -1] {
            model.selectOpenTab(invalid)
            #expect(model.session.selection == open.last?.id)
        }
        #expect(model.session.tabs.first?.state == .closed)
    }

    @Test func `Close uses sleeping tabs but skips closed pins and leaves the last tab to the window`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        let pin = Tab(pinned: true, state: .closed)
        let other = Tab(state: .asleep)
        let chosen = Tab()
        try await store.save(TabSession(tabs: [pin, other, chosen], selection: chosen.id), for: window)
        let model = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(window)
        model.selectOpenTab(3)
        #expect(model.session.selection == chosen.id)
        #expect(model.closeForShortcut())
        #expect(model.session.selection == other.id)
        #expect(!model.closeForShortcut())
        #expect(model.session.selection == other.id)
        #expect(model.session.tabs.first?.state == .closed)
    }

    @Test func `Archiving requires an old sleeping destination and a successful copy`() async throws {
        let site = try #require(AddressInput.destination("shore.example"))
        var tab = Tab(address: site, state: .asleep, inactiveSince: .distantPast)
        #expect(tab.archivable(days: 7, now: .now))
        #expect(!tab.archivable(days: 0, now: .now))
        tab.keepAwake = true
        #expect(!tab.archivable(days: 7, now: .now))
        tab.keepAwake = false
        tab.pinned = true
        #expect(!tab.archivable(days: 7, now: .now))
        tab.pinned = false
        tab.state = .open
        #expect(!tab.archivable(days: 7, now: .now))
        tab.state = .asleep
        let withQuery = try #require(AddressInput.destination("shore.example/?token=secret"))
        tab.address = withQuery
        #expect(!tab.archivable(days: 7, now: .now))

        let store = FakeTabStore()
        let window = UUID()
        let active = Tab()
        let old = Tab(address: site, state: .asleep, inactiveSince: .distantPast)
        try await store.save(TabSession(tabs: [active, old], selection: active.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(window)
        await tabs.tidy(days: 30) { _ in throw SavedTabs.Failure.invalid }
        #expect(tabs.archiveFailed && tabs.session.tabs.count == 2)
        await tabs.tidy(days: 30) { rows in #expect(rows == [old]) }
        #expect(tabs.session.tabs.map(\.id) == [active.id])
        let restored = try #require(tabs.restoreArchived(site))
        #expect(tabs.selected?.id == restored && tabs.selected?.address == site)
        let secret = TabsModel(store: nil) { _ in FakeTabPage() }
        await secret.restore(UUID())
        #expect(secret.restoreArchived(site) == nil)
        secret.shutdown()
    }

    #if os(macOS)
        @Test func `Recent cycling waits for release and respects cancellation and closed tabs`() async throws {
            let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
            defer { tabs.shutdown() }
            await tabs.restore(UUID())
            let first = try #require(tabs.session.selection)
            tabs.add()
            let second = try #require(tabs.session.selection)
            tabs.add()
            let third = try #require(tabs.session.selection)
            let cycle = RecentCycle()
            cycle.step(tabs, backward: false)
            #expect(cycle.items.map(\.id) == [third, second, first])
            #expect(tabs.session.selection == third)
            cycle.cancel()
            cycle.step(tabs, backward: true)
            cycle.finish(tabs)
            #expect(tabs.session.selection == first)
            cycle.step(tabs, backward: false)
            cycle.finish(tabs)
            #expect(tabs.session.selection == third)
            tabs.closeSelected()
            #expect(!tabs.recentTabs.contains { $0.id == third })
        }
    #endif

    @Test func `Search rejects replaced documents and cancelled work`() async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let page = try #require(tabs.current?.navigation)
        page.containsText = { $0 == "sea star" }
        #expect(await tabs.containing("sea star").count == 1)
        #expect(await tabs.containing("other").isEmpty)
        page.containsText = { [weak page] _ in
            page?.replacedDocument()
            return true
        }
        #expect(await tabs.containing("sea star").isEmpty)
        page.containsText = { _ in true }
        let search = Task { await tabs.containing("sea star") }
        search.cancel()
        #expect(await search.value.isEmpty)
    }

    /// Closing many tabs is one step, but it must leave everything as if each had closed by itself.
    @Test func `Closing many tabs at once still remembers the last ten and ends every page`() async throws {
        var pages: [FakeTabPage] = []
        let store = FakeTabStore()
        let model = TabsModel(store: store) { _ in
            let page = FakeTabPage()
            pages.append(page)
            return page
        }
        await model.restore(UUID())
        defer { model.shutdown() }
        for number in 0..<30 {
            model.current?.navigation.location = .web(
                try #require(AddressInput.destination("site\(number).example")), secure: true)
            model.add()
        }
        let front = try #require(model.session.selection), order = model.session.tabs.map(\.id)
        let pin = order[3]
        model.togglePin(pin)
        try #require(model.session.tabs.count == 31)
        model.closeAll(order)
        #expect(model.session.selection == front)
        #expect(model.session.tabs.map(\.id) == [pin, front])
        #expect(model.tab(pin)?.state == .closed && model.tab(order[8]) == nil)
        #expect(model.openTabs.map(\.id) == [front] && model.recentTabs.map(\.id) == [front])
        #expect(order.allSatisfy { $0 == front || model.document($0) == nil })
        await model.flush()
        #expect(!model.hasUnsavedChanges)
        var back: [String?] = []
        while model.canReopen {
            model.undoClose()
            back.append(model.selected?.address?.authority)
        }
        #expect(back == (20..<30).reversed().map { "site\($0).example" })
    }

    @Test(arguments: [false, true])
    func `A hover never wakes tabs or discloses a private destination`(privateWindow: Bool) async throws {
        let store = privateWindow ? nil : FakeTabStore()
        var created = 0
        let model = TabsModel(store: store) { _ in
            created += 1
            return FakeTabPage()
        }
        await model.restore(UUID())
        defer { model.shutdown() }
        let id = try #require(model.session.selection)
        let address = try #require(AddressInput.destination("shore.example"))
        model.current?.navigation.location = .web(address, secure: true)
        #expect(model.hoverTab(id) == nil)
        model.add()
        try #require(await model.sleep(id))
        let before = created
        #expect(model.hoverTab(id)?.address == (privateWindow ? nil : address))
        #expect(model.hoverTab(UUID()) == nil)
        #expect(created == before)
        #expect(model.session.tabs.first?.state == .asleep)
        model.split(with: id)
        #expect(model.hoverTab(id) == nil)
    }

    @Test(arguments: [false, true])
    func `Clicks leave unfinished groups alone and pin groups remain independent`(left: Bool) async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let pinned = try #require(tabs.session.selection)
        let address = try #require(AddressInput.destination("maps.example"))
        tabs.current?.navigation.location = .web(address, secure: true)
        tabs.togglePin(pinned)
        tabs.add()
        let other = try #require(tabs.session.selection)
        tabs.add()
        let source = try #require(tabs.selected)
        let original = tabs.current
        tabs.close(pinned)
        let order = tabs.session.tabs.map(\.id)
        let point = CGPoint(x: left ? 300 : 700, y: 150)
        tabs.splitTarget = CGRect(x: 240, y: 0, width: 700, height: 500)
        tabs.guideSplit(source, at: point)
        try #require(tabs.finishSplit(source.id, at: point))
        #expect(tabs.reservedLeft == left)
        #expect(tabs.current === original)
        #expect(tabs.companion == nil)
        tabs.select(other)
        #expect(tabs.session.selection == other)
        #expect(!tabs.grouped)
        #expect(tabs.leftSide(of: source.id) == left)
        #expect(tabs.groups[source.id]?.partner == nil)
        tabs.select(source.id)
        try #require(tabs.join(other, to: source.id))
        #expect(tabs.session.selection == other)
        #expect(tabs.companion === original)
        #expect(tabs.leftSide(of: source.id) == left)
        tabs.swapSides()
        #expect(tabs.leftSide(of: source.id) == !left)
        #expect(tabs.session.selection == other)
        let displaced = try #require(tabs.current)
        let firstGroup = try #require(tabs.pair)
        #expect(!tabs.join(pinned, to: source.id))
        #expect(!tabs.join(source.id, to: pinned))
        #expect(!tabs.join(UUID(), to: source.id))
        tabs.select(pinned)
        #expect(tabs.companion == nil)
        #expect(tabs.leftSide(of: pinned) == nil)
        #expect(tabs.session.selection == pinned)
        #expect(tabs.selected?.pinned == true)
        #expect(!displaced.navigation.paired)
        #expect(displaced.navigation.passive)
        #expect(tabs.session.tabs.map(\.id) == order)
        tabs.beginSplit()
        #expect(tabs.groups.count == 3)
        tabs.add()
        let fourth = try #require(tabs.session.selection)
        try #require(tabs.join(fourth, to: pinned))
        #expect(tabs.blocks.count == 2)
        #expect(tabs.groups.count == 4)
        #expect(tabs.leftSide(of: pinned) == true)
        tabs.select(other)
        #expect(tabs.pair == firstGroup)
        #expect(tabs.current === displaced)
        #expect(tabs.companion === original)
        tabs.swapSides(of: fourth)
        #expect(tabs.leftSide(of: pinned) == false)
        #expect(tabs.pair == firstGroup)
        #expect(tabs.openTabs.map(\.id) == [fourth, pinned, firstGroup.first, firstGroup.second])
        tabs.selectOpenTab(1)
        #expect(tabs.session.selection == fourth)
        tabs.selectOpenTab(2)
        #expect(tabs.session.selection == pinned)
        tabs.selectOpenTab(9)
        #expect(tabs.session.selection == firstGroup.second)
        tabs.select(fourth)
        tabs.advance(by: 1)
        #expect(tabs.session.selection == pinned)
        tabs.advance(by: 1)
        #expect(tabs.session.selection == firstGroup.first)
        tabs.ungroup(pinned)
        #expect(tabs.pair == firstGroup)
        tabs.close(fourth)
        tabs.separate()
        #expect(!tabs.grouped)
        #expect(tabs.groups.isEmpty)
        tabs.select(pinned)
        #expect(tabs.session.selection == pinned)
        #expect(tabs.session.tabs.map(\.id) == order)
    }

    @Test func `A split proposal changes sides without opening a page and cancels outside its window`() async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let source = try #require(tabs.selected)
        tabs.add()
        let base = try #require(tabs.session.selection)
        tabs.splitTarget = CGRect(x: 250, y: 50, width: 800, height: 600)
        let left = CGPoint(x: 420, y: 400)
        let right = CGPoint(x: 930, y: 200)
        tabs.guideSplit(source, at: left)
        #expect(tabs.landing?.leading == true)
        #expect(tabs.landing?.point == CGPoint(x: 170, y: 350))
        let entry = tabs.landing
        tabs.guideSplit(source, at: CGPoint(x: 450, y: 300))
        #expect(tabs.landing == entry)
        tabs.guideSplit(source, at: right)
        #expect(tabs.landing?.leading == false)
        #expect(tabs.session.selection == base)
        #expect(tabs.pair == nil)
        #expect(!tabs.finishSplit(source.id, at: .zero))
        #expect(tabs.landing == nil)
        tabs.guideSplit(source, at: right)
        tabs.guideSplit(source, at: nil)
        #expect(!tabs.finishSplit(source.id, at: right))
        tabs.guideSplit(source, at: left)
        #expect(tabs.finishSplit(source.id, at: left))
        #expect(tabs.pair == nil)
        #expect(tabs.reservedLeft == true)
        #expect(tabs.session.selection == source.id)
        #expect(tabs.landing == nil)
    }

    @Test(arguments: [false, true])
    func `A second drop follows the divider even over the occupied pane`(left: Bool) async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let source = try #require(tabs.selected)
        tabs.add()
        let first = try #require(tabs.session.selection)
        tabs.beginSplit()
        tabs.splitTarget = CGRect(x: 250, y: 0, width: 800, height: 600)
        tabs.splitDivider = 725
        let near = CGPoint(x: 700, y: 100)
        let far = CGPoint(x: 760, y: 100)
        tabs.guideSplit(source, at: near)
        #expect(tabs.landing?.leading == true)
        tabs.guideSplit(source, at: far)
        #expect(tabs.landing?.leading == false)
        #expect(tabs.leftSide(of: first) == true)
        #expect(!tabs.finishSplit(source.id, at: .zero))
        #expect(tabs.reservedLeft == true)
        tabs.guideSplit(source, at: near)
        try #require(tabs.finishSplit(source.id, at: left ? near : far))
        #expect(tabs.leftSide(of: first) == !left)
        #expect(tabs.leftSide(of: source.id) == left)
        #expect(tabs.session.selection == source.id)
        #expect(tabs.companion?.navigation.passive == true)
        tabs.add()
        let standalone = tabs.session.selection
        #expect(await tabs.sleep(first))
        #expect(await tabs.sleep(source.id))
        #expect(tabs.session.selection == standalone)
        tabs.select(first)
        #expect(tabs.current?.navigation.passive == false)
        #expect(tabs.companion?.navigation.passive == true)
        #expect(tabs.companion?.navigation.paired == true)
        #expect(tabs.leftSide(of: first) == !left)
    }

    @Test func `Split identity moves with selection and neither visible tab sleeps`() async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        let first = try #require(tabs.session.selection)
        let shore = try #require(AddressInput.destination("tidewater.example"))
        let other = try #require(AddressInput.destination("stars.example"))
        tabs.current?.navigation.location = .web(shore, secure: true)
        tabs.add()
        let second = try #require(tabs.session.selection)
        tabs.current?.navigation.location = .web(other, secure: true)
        tabs.split(with: UUID())
        #expect(tabs.pair == nil)
        tabs.split(with: first)
        #expect(tabs.groups[second]?.anchor == second)
        #expect(tabs.session.selection == first)
        #expect(tabs.current?.navigation.secureSite == "tidewater.example")
        #expect(tabs.companion?.navigation.secureSite == "stars.example")
        let peer = try #require(tabs.companion?.navigation)
        peer.canAnswer = { true }
        #expect(!peer.canAnswerDevice)
        #expect(peer.fullScreenSite(at: other.url) == nil)
        #expect(await tabs.sleep(second) == false)
        tabs.select(second)
        #expect(tabs.current?.navigation === peer)
        #expect(tabs.current?.navigation.secureSite == "stars.example")
        #expect(tabs.companion?.navigation.passive == true)
        #expect(await tabs.sleep(first) == false)
        tabs.closeSelected()
        #expect(tabs.pair == nil && tabs.session.selection == first)
        #expect(tabs.current?.navigation.passive == false)
    }

    @Test func `Only an ordinary window can undo and redo a closed tab`() async throws {
        let model = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        model.add()
        let id = try #require(model.session.selection)
        model.current?.draft = "unsent"
        model.closeSelected()
        #expect(model.canReopen)
        model.undoClose()
        #expect(model.session.selection == id)
        #expect(model.current?.draft == "")
        #expect(model.canReclose)
        model.redoClose()
        #expect(!model.session.tabs.contains { $0.id == id })
        model.undoClose()
        model.current?.draft = "do not close"
        model.redoClose()
        #expect(model.session.selection == id)
        // Deleted history leaves no closed tab that still knows its address, in either direction.
        model.current?.draft = ""
        model.closeSelected()
        #expect(model.canReopen)
        model.forgetClosed()
        #expect(!model.canReopen && !model.canReclose)
        let count = model.session.tabs.count
        model.undoClose()
        #expect(model.session.tabs.count == count)
        let temporary = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { temporary.shutdown() }
        await temporary.restore(UUID())
        temporary.closeSelected()
        #expect(!temporary.canReopen)
    }

    @Test func `A native start makes no page or timer and saves only a committed visit`() async throws {
        var loads: [PageRestoration] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request)
            return FakeTabPage()
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        tabs.add()
        #expect(tabs.current == nil)
        #expect(tabs.scheduledChecks == 0)
        #expect(loads.isEmpty)
        let address = try #require(AddressInput.destination("birds.example"))
        #expect(tabs.visitFromStart(address))
        #expect(!tabs.visitFromStart(address))
        #expect(loads.count == 1)
        #expect(loads.first?.address == address)
        #expect(tabs.selected?.address == nil)
        #expect(tabs.current?.navigation.recordInitialVisit == true)
        tabs.current?.navigation.location = .web(address, secure: true)
        #expect(tabs.selected?.address == address)
    }

    @Test func `An explicit background link stays dormant and its opener keeps focus`() async throws {
        var made = 0
        let model = TabsModel(store: nil) { _ in
            made += 1
            return FakeTabPage()
        }
        defer { model.shutdown() }
        await model.restore(UUID())
        let parent = try #require(model.selected)
        let source = try #require(model.current?.navigation)
        let address = try #require(AddressInput.destination("birds.example"))
        let open = try #require(source.openBackgroundTab)
        #expect(!open(address))
        source.canAnswer = { true }
        try #require(open(address))
        #expect(model.session.selection == parent.id)
        let child = try #require(model.session.tabs.last)
        #expect(child.parent == parent.id && child.address == address && child.state == .asleep)
        #expect(made == 1)
        model.select(child.id)
        #expect(made == 2)
        #expect(model.current?.navigation.recordInitialVisit == true)
        #expect(!open(address))
    }

    @Test func `Only the foreground page can open a child and nesting stays one level deep`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let root = try #require(model.selected)
        let source = try #require(model.current?.navigation)
        let address = try #require(AddressInput.destination("birds.example"))
        model.openChild(address, from: source)
        #expect(model.selected?.parent == root.id)
        #expect(model.selected?.address == address)
        model.openChild(address, from: source)
        #expect(model.session.tabs.count == 2)
        let child = try #require(model.current?.navigation)
        model.openChild(address, from: child)
        #expect(model.selected?.parent == root.id)
        model.select(root.id)
        model.closeSelected()
        #expect(model.session.tabs.allSatisfy { $0.parent == nil })
    }

    @Test func `Pins close without a live page and reopen at their destination`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        var restored: WebAddress?
        let model = TabsModel(store: store) { state in
            restored = state.address
            return FakeTabPage()
        }
        defer { model.shutdown() }
        await model.restore(window)
        let page = try #require(model.current as? FakeTabPage)
        let id = try #require(model.session.selection)
        let address = try #require(AddressInput.destination("birds.example"))
        page.navigation.location = .web(address, secure: false)
        model.togglePin()
        model.closeSelected()
        #expect(page.closed)
        #expect(model.current == nil)
        #expect(model.session.tabs.first?.state == .closed)
        await model.flush()
        #expect(try await store.load(window) == model.session)
        model.reopenPin()
        #expect(model.session.selection == id)
        #expect(restored == address)
        #expect(model.selected?.state == .open)
        model.togglePin()
        model.closeSelected()
        #expect(!model.session.tabs.contains { $0.id == id })
        await model.flush()
        #expect(try await store.load(window)?.tabs.first?.address == nil)
    }

    @Test(arguments: [
        PageActivity(playing: true), PageActivity(camera: true),
        PageActivity(microphone: true), PageActivity(possibleEdits: true),
    ])
    func `Activity protects a background page`(activity: PageActivity) async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let page = try #require(model.current as? FakeTabPage)
        let id = try #require(model.session.selection)
        page.activity = activity
        model.add()
        #expect(await !model.sleep(id))
        #expect(!page.closed)
        page.activity = PageActivity()
        #expect(await model.sleep(id))
        #expect(page.closed)
        #expect(model.session.tabs.first?.state == .asleep)
        model.select(id)
        #expect(model.selected?.state == .open)
        #expect(model.current !== page)
    }

    @Test func `Selection and keep awake prevent eviction even during a sleep check`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let original = try #require(model.current as? FakeTabPage)
        let id = try #require(model.session.selection)
        #expect(await !model.sleep(id))
        model.toggleAwake()
        model.add()
        #expect(model.scheduledChecks == 0)
        #expect(await !model.sleep(id))
        model.select(id)
        #expect(model.current === original)
        model.toggleAwake()
        model.add()
        #expect(model.scheduledChecks == 2)
        original.onCheck = { [weak model] in model?.select(id) }
        #expect(await !model.sleep(id))
        #expect(model.current === original)
        #expect(!original.closed)
    }

    @Test func `A private session neither reads nor replaces an ordinary window`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        let saved = TabSession.initial
        try await store.save(saved, for: window)
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        #expect(!model.allowsPictures)
        await model.restore(window)
        #expect(model.session != saved)
        model.add()
        model.togglePin()
        await model.flush()
        model.shutdown()
        #expect(await store.saves == 1)
        #expect(try await store.load(window) == saved)
    }

    @Test func `A new database connection restores pins and explicit discard deletes them`() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let location = directory.appending(path: "Tabs.store")
        let original = TabsModel(store: LocalTabStore(location: location)) { _ in FakeTabPage() }
        let window = UUID()
        await original.restore(window)
        original.togglePin()
        original.closeSelected()
        await original.flush()
        try #require(!original.storageFailed)
        original.shutdown()
        let store = LocalTabStore(location: location)
        let restored = TabsModel(store: store) { _ in FakeTabPage() }
        await restored.restore(window)
        #expect(restored.session.tabs.first?.state == .closed)
        #expect(restored.current == nil)
        restored.reopenPin()
        #expect(restored.selected?.pinned == true)
        restored.discardWindow()
        restored.shutdown()
        await restored.flush()
        #expect(try await store.load(window) == nil)
    }

    @Test func `An unreadable window stays intact until explicitly discarded`() async throws {
        let store = FakeTabStore()
        let id = UUID()
        let saved = TabSession.initial
        try await store.save(saved, for: id)
        await store.failNext(read: true)
        let model = TabsModel(store: store) { _ in FakeTabPage() }
        await model.restore(id)
        #expect(model.storageFailed)
        model.add()
        await model.flush()
        #expect(try await store.load(id) == saved)
        model.discardWindow()
        model.shutdown()
        await model.flush()
        #expect(try await store.load(id) == nil)
    }

    @Test func `An unavailable scene cannot claim a different window’s tabs`() {
        let key = "test-scene-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let deleted = UUID()
        let live = UUID()
        let remaining = UUID()
        let fallback = UUID()
        UserDefaults.standard.set([live, remaining, fallback].map(\.uuidString), forKey: key)
        let store = FakeTabStore()
        let registry = WindowSessions(key: key, store: store)
        func attach(_ requested: UUID?) -> UUID {
            registry.attach(requested, tabs: TabsModel(store: store) { _ in FakeTabPage() })
        }
        #expect(attach(live) == live)
        let stale = attach(deleted)
        let duplicate = attach(live)
        #expect(![deleted, live, remaining, fallback].contains(stale))
        #expect(![deleted, live, remaining, fallback, stale].contains(duplicate))
        #expect(attach(remaining) == remaining)
        #expect(attach(nil) == fallback)
    }

    @Test(arguments: [false, true])
    func `Closing and quitting restore only pins without starting a page`(quit: Bool) async throws {
        let key = "test-pins-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = FakeTabStore()
        let registry = WindowSessions(key: key, store: store)
        let model = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        let id = registry.attach(nil, tabs: model)
        let address = try #require(AddressInput.destination("garden.example"))
        let pin = Tab(address: address, pinned: true, keepAwake: true)
        let other = Tab(address: address)
        try await store.save(TabSession(tabs: [pin, other], selection: other.id), for: id)
        await model.restore(id)
        await store.failWrites(1)
        if quit {
            await registry.closeForQuit()
        } else {
            registry.detach(model)
            await registry.finishClosing()
        }
        let next = WindowSessions(key: key, store: store)
        let restored = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        defer { restored.shutdown() }
        let restoredID = next.attach(nil, tabs: restored)
        #expect(restoredID == id)
        await restored.restore(restoredID)
        #expect(restored.current == nil)
        #expect(restored.session.selection == nil)
        #expect(restored.session.tabs == [Tab(id: pin.id, address: address, pinned: true, state: .closed)])
        restored.select(pin.id)
        #expect(restored.closeForShortcut())
        #expect(restored.current == nil)
        #expect(!restored.closeForShortcut())
    }

    @Test func `The launch shelf gets one start tab only on return and rejects a stale home`() async throws {
        let store = FakeTabStore()
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        let id = UUID()
        let address = try #require(AddressInput.destination("garden.example"))
        let pin = Tab(address: address, pinned: true)
        try await store.save(TabSession(tabs: [pin], selection: pin.id), for: id)
        await tabs.restore(id, fresh: true)
        #expect(tabs.session.selection == nil)
        tabs.select(pin.id)
        #expect(tabs.session.tabs.count == 1)
        #expect(tabs.returnToShelf(UUID()) == nil)
        #expect(tabs.returnToShelf(pin.id) == nil)
        let home = try #require(tabs.returnToShelf(nil))
        #expect(tabs.current == nil)
        tabs.select(pin.id)
        #expect(tabs.returnToShelf(home) == home)
        #expect(tabs.session.tabs.count == 2)
    }

    @Test func `Closing the last website leaves the start page before the window closes`() async throws {
        let model = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let address = try #require(AddressInput.destination("garden.example"))
        try #require(model.visitFromStart(address))
        #expect(model.closeForShortcut())
        #expect(model.current == nil)
        #expect(model.selected?.address == nil)
        #expect(!model.closeForShortcut())
        #expect(!model.retainPinsOnClose())
    }

    @Test func `A failed deletion is retried on launch and never restored`() async throws {
        let key = "test-removal-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = FakeTabStore()
        let windows = WindowSessions(key: key, store: store)
        let model = TabsModel(store: store) { _ in FakeTabPage() }
        let id = windows.attach(nil, tabs: model)
        await model.restore(id)
        model.togglePin()
        await model.flush()
        await store.failNext(delete: true)
        windows.detach(model)
        await windows.finishClosing()
        #expect(try await store.load(id) != nil)
        let next = WindowSessions(key: key, store: store)
        let newModel = TabsModel(store: store) { _ in FakeTabPage() }
        let newID = next.attach(id, tabs: newModel)
        #expect(newID != id)
        await next.finishClosing()
        #expect(try await store.load(id) == nil)
        #expect(UserDefaults.standard.stringArray(forKey: key) == [newID.uuidString])
    }

    @Test func `An ineligible document receives one check per idle period`() async throws {
        let model = TabsModel(store: nil, delay: .milliseconds(10)) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let page = try #require(model.current as? FakeTabPage)
        let id = try #require(model.session.selection)
        page.activity = PageActivity(possibleEdits: true)
        var checks = 0
        page.onCheck = { checks += 1 }
        model.add()
        #expect(model.scheduledChecks == 1)
        await model.waitForIdleCheck(id)
        #expect(checks == 1)
        #expect(model.scheduledChecks == 0)
        model.select(id)
        page.activity = PageActivity()
        model.add()
        #expect(!page.closed)
        await model.waitForIdleCheck(id)
        #expect(checks == 2)
        #expect(page.closed)
    }

    @Test func `A failed save after closing a tab retries before quit`() async throws {
        let store = FakeTabStore()
        let id = UUID()
        let model = TabsModel(store: store) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(id)
        model.add()
        await model.flush()
        let closed = try #require(model.session.selection)
        await store.failWrites(1)
        model.closeSelected()
        await model.flush()
        #expect(try await store.load(id)?.tabs.contains { $0.id == closed } == false)
    }

    @Test func `A canceled quit never marks a recovered window for deletion`() async throws {
        let key = "test-cancel-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = FakeTabStore()
        let registry = WindowSessions(key: key, store: store)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        let id = registry.attach(nil, tabs: tabs)
        await tabs.restore(id)
        tabs.add()
        await tabs.flush()
        await store.failWrites(2)
        tabs.closeSelected()
        await registry.prepareToQuit()
        try #require(tabs.hasUnsavedChanges)
        #expect(UserDefaults.standard.stringArray(forKey: key) == [id.uuidString])
        // Cancel the pending quit. A subsequent edit can now save successfully.
        tabs.add()
        await tabs.flush()
        try #require(!tabs.hasUnsavedChanges)
        let next = WindowSessions(key: key, store: store)
        let fresh = TabsModel(store: store) { _ in FakeTabPage() }
        defer { fresh.shutdown() }
        #expect(next.attach(id, tabs: fresh) == id)
        await next.finishClosing()
        #expect(try await store.load(id)?.tabs.map(\.id) == tabs.session.tabs.map(\.id))
    }

    @Test func `A navigation during the last history write survives quit`() async throws {
        let key = "test-late-visit-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = FakeTabStore()
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        let site = try #require(AddressInput.destination("birds.example"))
        let history = LibraryModel(testing: { entries in
            #expect(entries.count == 1)
            tabs.current?.navigation.location = .web(site, secure: true)
        })
        let registry = WindowSessions(testing: ScriptPolicy(), key: key, history: history)
        let id = registry.attach(nil, tabs: tabs)
        await tabs.restore(id)
        tabs.add()
        await tabs.flush()
        // A transient first failure makes this independent of when the save task runs.
        await store.failWrites(1)
        history.record(site, title: "Birds")
        await registry.prepareToQuit()
        registry.confirmQuit()
        #expect(!tabs.hasUnsavedChanges)
        let next = WindowSessions(key: key, store: store)
        await next.finishClosing()
        let restored = TabsModel(store: store) { _ in FakeTabPage() }
        defer { restored.shutdown() }
        let reopened = next.attach(id, tabs: restored)
        #expect(reopened == id)
        await restored.restore(reopened)
        #expect(restored.session.tabs.map(\.id) == tabs.session.tabs.map(\.id))
        #expect(restored.selected?.address == site)
    }

    @Test func `A navigation replacing a retry gets its own retry before quit`() async throws {
        let key = "test-replacement-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let site = try #require(AddressInput.destination("birds.example"))
        var attempts = 0
        weak var page: PageNavigation?
        let store = FakeTabStore {
            attempts += 1
            switch attempts {
            case 1, 3: throw SavedTabs.Failure.invalid
            case 2: page?.location = .web(site, secure: true)
            default: break
            }
        }
        let registry = WindowSessions(key: key, store: store)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        let id = registry.attach(nil, tabs: tabs)
        await tabs.restore(id)
        tabs.add()
        page = tabs.current?.navigation
        await registry.prepareToQuit()
        registry.confirmQuit()
        #expect(attempts == 4)
        #expect(!tabs.hasUnsavedChanges)
        let next = WindowSessions(key: key, store: store)
        await next.finishClosing()
        let restored = TabsModel(store: store) { _ in FakeTabPage() }
        defer { restored.shutdown() }
        let reopened = next.attach(id, tabs: restored)
        #expect(reopened == id)
        await restored.restore(reopened)
        #expect(restored.session.tabs.map(\.id) == tabs.session.tabs.map(\.id))
        #expect(restored.selected?.address == site)
    }

    @Test func `Persistent failure at quit prevents reopening a closed destination`() async throws {
        let key = "test-quit-" + UUID().uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let store = FakeTabStore()
        let registry = WindowSessions(key: key, store: store)
        let model = TabsModel(store: store) { _ in FakeTabPage() }
        defer { model.shutdown() }
        let id = registry.attach(nil, tabs: model)
        await model.restore(id)
        model.add()
        let site = try #require(AddressInput.destination("birds.example"))
        model.current?.navigation.location = .web(site, secure: false)
        await model.flush()
        #expect(try await store.load(id)?.tabs.last?.address == site)
        await store.failWrites(2)
        model.closeSelected()
        await registry.prepareToQuit()
        #expect(model.hasUnsavedChanges)
        registry.confirmQuit()
        let next = WindowSessions(key: key, store: store)
        let fresh = TabsModel(store: store) { _ in FakeTabPage() }
        let other = next.attach(id, tabs: fresh)
        #expect(other != id)
        await next.finishClosing()
        #expect(try await store.load(id) == nil)
    }

    @Test(arguments: [true, false])
    func `Retry loads the saved address in the same tab after an initial failure or a crash`(crash: Bool) async throws {
        let store = FakeTabStore()
        let id = UUID()
        let site = try #require(AddressInput.destination("birds.example"))
        let tab = Tab(address: site)
        try await store.save(TabSession(tabs: [tab], selection: tab.id), for: id)
        var addresses: [WebAddress?] = []
        var engines: [FakePage] = []
        let model = TabsModel(store: store) { state in
            addresses.append(state.address)
            let engine = FakePage()
            engines.append(engine)
            return BrowserModel(engine: engine, restoration: state)
        }
        defer { model.shutdown() }
        await model.restore(id)
        let first = try #require(model.current as? BrowserModel)
        _ = first.open()
        if crash {
            engines.first?.report?(true)
            first.draft = "unsent search"
            first.navigation.failure = .terminated
        }
        engines.first?.report?(false)
        #expect(first.phase == .failed)
        model.retrySelected()
        let second = try #require(model.current as? BrowserModel)
        _ = second.open()
        engines.last?.report?(true)
        #expect(second.phase == .ready)
        #expect(model.session.selection == tab.id)
        #expect(addresses == [site, site])
        #expect(first.draft.isEmpty)
        #expect(second.draft == (crash ? "unsent search" : ""))
        model.closeSelected()
        #expect(second.draft.isEmpty)
    }

    @Test func `An idle background page sleeps automatically`() async throws {
        let model = TabsModel(store: nil, delay: .milliseconds(10)) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        let page = try #require(model.current as? FakeTabPage)
        let id = try #require(model.session.selection)
        model.add()
        try #require(model.scheduledChecks == 1)
        await model.waitForIdleCheck(id)
        #expect(model.scheduledChecks == 0)
        #expect(page.closed)
        #expect(model.session.tabs.first?.state == .asleep)
    }

    @Test(arguments: [1, 100])
    func `SwiftData restores just the selected tab and removes an empty session`(count: Int) async throws {
        let store = LocalTabStore(temporary: true)
        let window = UUID()
        let tabs = (0..<count).map { _ in Tab() }
        try await store.save(TabSession(tabs: tabs, selection: tabs.last?.id), for: window)
        var made = 0
        let model = TabsModel(store: store) { _ in
            made += 1
            return FakeTabPage()
        }
        defer { model.shutdown() }
        await model.restore(window)
        #expect(!model.storageFailed)
        #expect(model.session.tabs.count == count)
        #expect(model.selected?.id == tabs.last?.id)
        #expect(model.session.tabs.filter { $0.state == .asleep }.count == count - 1)
        #expect(made == 1)
        try await store.save(TabSession(tabs: [], selection: nil), for: window)
        #expect(try await store.load(window) == nil)
    }

    @Test func `Invalid metadata cannot restore duplicate identities or unsafe addresses`() throws {
        let tab = Tab()
        let duplicate = TabSession(tabs: [tab, tab], selection: tab.id)
        let data = try JSONEncoder().encode(SavedTabs(duplicate))
        #expect(throws: SavedTabs.Failure.invalid) { try SavedTabs.restore(data) }
        let url = try #require(URL(string: "http://example.com"))
        let plain = try #require(WebAddress(url))
        let unsafeTab = Tab(address: plain)
        let invalid = TabSession(tabs: [unsafeTab], selection: unsafeTab.id)
        let bytes = try JSONEncoder().encode(SavedTabs(invalid))
        let sanitized = try SavedTabs.restore(bytes)
        #expect(sanitized.tabs.count == 1)
        #expect(sanitized.tabs.first?.address == nil)
        let injected = """
            {"entries":[{"id":"\(tab.id)","address":"\(url.absoluteString)","pinned":false,
            "keepAwake":false,"closed":false}],"selection":"\(tab.id)"}
            """
        #expect(throws: SavedTabs.Failure.invalid) { try SavedTabs.restore(Data(injected.utf8)) }
        #expect(throws: SavedTabs.Failure.invalid) { try SavedTabs.restore(Data(count: 16 * 1024 * 1024 + 1)) }
    }

    @Test func `Quit waits for the latest queued save in shared storage`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Tabs.store")
        let store = LocalStorage(location: file, initialSpace: UUID())
        let windows = WindowSessions(key: nil, store: store)
        let model = TabsModel(store: store) { _ in FakeTabPage() }
        defer { model.shutdown() }
        let id = windows.attach(nil, tabs: model)
        await model.restore(id)
        for _ in 0..<20 { model.add() }
        let latest = try #require(model.session.tabs.last?.id)
        try #require(model.session.selection == latest)
        model.togglePin()
        try #require(model.hasUnsavedChanges)
        await windows.prepareToQuit()
        #expect(!model.hasUnsavedChanges)
        let reopened = LocalStorage(location: file)
        let saved = try #require(try await reopened.load(id))
        #expect(saved.tabs.map(\.id) == model.session.tabs.map(\.id))
        #expect(saved.selection == latest)
        #expect(saved.tabs.first?.id == latest)
        #expect(saved.tabs.filter(\.pinned).map(\.id) == [latest])
    }
}
