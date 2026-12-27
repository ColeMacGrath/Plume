import Foundation
import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks the window's presentation independently of WebKit.
@MainActor struct BrowserTests {
    @Test func explicitPrivateHTTPRequiresAChoiceBeforeLoading() throws {
        let address = try #require(AddressInput.destination("http://192.168.1.1:8080/panel"))
        let offer = try #require(address.upgrade)
        let engine = FakePage()
        let first = BrowserModel(engine: engine, restoration: PageRestoration(address: address))
        defer { first.close() }
        #expect(first.phase == .failed)
        #expect(first.navigation.httpOffer == offer)
        #expect(!first.navigation.isLoading)
        #expect(engine.report == nil)
        let page = FakePage.website()
        defer { page.close() }
        let previous = page.navigation.location
        #expect(page.submit("http://192.168.1.1:8080/panel"))
        #expect(page.navigation.httpOffer == offer)
        #expect(page.navigation.location == previous)
        page.returnToPage()
        #expect(page.navigation.httpOffer == nil)
        #expect(page.submit("http://192.168.1.1:8080/panel"))
        #expect(page.navigation.httpOffer == offer)
        for text in ["192.168.1.1", "https://192.168.1.1", "http://birds.example", "http://10.0.0.1/?token=abc"] {
            let checked = try #require(AddressInput.destination(text))
            let secure = BrowserModel(engine: FakePage(), restoration: PageRestoration(address: checked))
            #expect(secure.navigation.httpOffer == nil)
            #expect(secure.phase == .loading)
            secure.close()
        }
    }

    @Test func `Opening a first address reveals only its authority until a different site commits`() throws {
        let target = try #require(AddressInput.destination("https://birds.example:8443/nest?q=red#egg"))
        let redirected = try #require(AddressInput.destination("https://shore.example"))
        let engine = FakePage()
        let model = BrowserModel(engine: engine, restoration: PageRestoration(address: target))
        _ = model.open()
        #expect(model.openingAuthority == "birds.example:8443")
        #expect(model.navigation.location == .empty)
        #expect(model.navigation.secureSite == nil)
        #expect(model.navigation.scriptSite == nil)
        #expect(model.draft.isEmpty)
        model.navigation.location = .web(redirected, secure: false)
        #expect(model.openingAuthority == nil)
        #expect(model.navigation.secureSite == nil)
        engine.report?(true)
        #expect(model.openingAuthority == nil)
        model.close()
        #expect(model.openingAuthority == nil)
    }

    /// The requested address can be copied or replaced while nothing has loaded, without counting as a site.
    @Test func `An opening address is available for editing until a document or a failure arrives`() throws {
        let target = try #require(AddressInput.destination("https://birds.example:8443/nest?q=red#egg"))
        let engine = FakePage()
        let model = BrowserModel(engine: engine, restoration: PageRestoration(address: target))
        defer { model.close() }
        _ = model.open()
        #expect(model.openingAddress == target)
        // Typing hides the label but keeps the address, and never supplies a verified site.
        model.draft = "shore"
        #expect(model.openingAuthority == nil && model.openingAddress == target)
        #expect(model.navigation.secureSite == nil && model.navigation.siteDetailsSite == nil)
        model.navigation.location = .web(target, secure: false)
        #expect(model.openingAddress == nil)
        model.navigation.location = .empty
        engine.report?(false)
        #expect(model.openingAddress == nil)
        #expect(!model.submit("shore.example"))
    }

    @Test func `Early presentation leaves progress active and late failure still covers the page`() throws {
        let address = try #require(AddressInput.destination("garden.example"))
        let engine = FakePage()
        let model = BrowserModel(engine: engine, restoration: PageRestoration(address: address))
        defer { model.close() }
        _ = model.open()
        model.navigation.progress = 0.9
        model.navigation.location = .web(address, secure: false)
        #expect(model.phase == .loading)
        model.navigation.location = .web(address, secure: true)
        let present = try #require(model.navigation.onFirstPresentation)
        present()
        #expect(model.phase == .ready)
        #expect(model.navigation.isLoading)
        #expect(model.navigation.progress == 0.9)
        engine.report?(false)
        present()
        #expect(model.phase == .failed)
    }

    @Test(arguments: EngineKind.allCases)
    func `Site information remains available for a verified loading document`(engine: EngineKind) throws {
        let page = PageNavigation()
        page.engine = engine
        page.scripts = ScriptPolicy.preview(available: true, failure: nil)
        let first = try #require(AddressInput.destination("birds.example:8443"))
        let second = try #require(AddressInput.destination("shore.example"))
        page.progress = 0.4
        page.awaitingSiteCommit = true
        #expect(page.siteDetailsSite == nil)
        page.location = .web(first, secure: true)
        #expect(page.siteDetailsSite == nil)
        #expect(page.scriptSite == nil)
        page.awaitingSiteCommit = false
        #expect(page.siteDetailsSite == "birds.example:8443")
        #expect(page.scriptSite == nil)
        page.progress = nil
        #expect(page.siteDetailsSite == "birds.example:8443")
        #expect(page.scriptSite == "birds.example:8443")

        page.awaitingSiteCommit = true
        page.progress = 0.2
        #expect(page.siteDetailsSite == nil)
        page.location = .web(second, secure: false)
        page.awaitingSiteCommit = false
        #expect(page.siteDetailsSite == nil)
        page.location = .web(second, secure: true)
        #expect(page.siteDetailsSite == "shore.example")
        page.failure = .certificate
        #expect(page.siteDetailsSite == nil)
        page.reset()
        #expect(page.siteDetailsSite == nil)
    }

    @Test func `A failed first request never supplies a resting site`() throws {
        let target = try #require(AddressInput.destination("birds.example"))
        let engine = FakePage()
        let model = BrowserModel(engine: engine, restoration: PageRestoration(address: target))
        _ = model.open()
        engine.report?(false)
        #expect(model.openingAuthority == nil)
        #expect(model.navigation.location == .empty)
        #expect(model.navigation.secureSite == nil)
        model.close()
    }

    @Test func `Only an active document load supplies progress and enables Stop`() {
        let navigation = PageNavigation()
        #expect(!navigation.isLoading)
        for fraction in [0.0, 0.4, 1.0] {
            navigation.progress = fraction
            #expect(navigation.isLoading)
            #expect(navigation.progress == fraction)
        }
        navigation.progress = nil
        #expect(!navigation.isLoading)
    }

    @Test func `A shared link preserves the encoded path and drops secrets and drafts`() throws {
        let address = try #require(AddressInput.destination("birds.example:9443/a%2Fb?secret=123#token"))
        let link = PageOutput.link(.web(address, secure: true))
        #expect(link?.absoluteString == "https://birds.example:9443/a%2Fb")
        #expect(PageOutput.link(.web(address, secure: false)) == nil)
        #expect(PageOutput.link(.empty) == nil)
        #expect(PageOutput.link(.local) == nil)
    }

    @Test func `Zoom is bounded and shared only within the selected profile`() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = UUID()
        let first = SiteZoom(space: space, defaults: defaults)
        first.set(125, for: "birds.example")
        first.set(999, for: "birds.example")
        let next = SiteZoom(space: space, defaults: defaults)
        #expect(next.percent(for: "birds.example") == 125)
        #expect(next.percent(for: "birds.example:444") == 100)
        #expect(SiteZoom(space: UUID(), defaults: defaults).percent(for: "birds.example") == 100)
        let memory = SiteZoom(defaults: defaults)
        memory.set(150, for: "birds.example")
        #expect(SiteZoom(defaults: defaults).percent(for: "birds.example") == 100)
        next.set(100, for: "birds.example")
        #expect(SiteZoom(space: space, defaults: defaults).percent(for: "birds.example") == 100)
    }

    #if os(macOS)
        @Test func `Find coalesces edits and forgets pending matches on dismissal`() async throws {
            let page = PageNavigation()
            let find = FindModel()
            var calls: [String] = []
            var replies: [(Bool) -> Void] = []
            page.find = { phrase, backwards, reply in
                calls.append((backwards ? "-" : "+") + phrase)
                replies.append(reply)
            }
            find.show()
            await find.submit(on: page)
            #expect(calls.isEmpty)
            find.text = "old"
            find.move(backwards: false)
            await find.submit(on: page)
            find.text = "new"
            find.move(backwards: true)
            await find.submit(on: page)
            try #require(calls == ["+old"])
            replies.removeFirst()(true)
            #expect(find.matched == nil)
            try #require(calls == ["+old", "-new"])
            find.dismiss(on: page)
            replies.removeFirst()(true)
            #expect(calls.last == "+")
            #expect(find.text.isEmpty && !find.visible && find.matched == nil)
        }
    #endif

    #if os(macOS)
        @Test(arguments: PageFailure.allCases)
        func `Each failure has an offline gallery entry`(reason: PageFailure) {
            #expect(SampleScreen(rawValue: reason.rawValue) != nil)
        }
    #endif

    @Test func `A certificate error never resubmits a stored request and Back clears the failure`() throws {
        let browser = FakePage.website()
        defer { browser.close() }
        let page = browser.navigation
        let previous = page.location
        page.failure = .certificate
        page.failed = true
        let different = try #require(AddressInput.destination("different.example"))
        page.retryAddress = different
        browser.retryFailure()
        #expect(page.location == previous)
        #expect(page.failure == .certificate)
        browser.returnToPage()
        #expect(page.location == previous)
        #expect(page.retryAddress == nil)
        #expect(page.failure == nil)
        #expect(!page.failed)
    }

    @Test func `An unsent address prevents sleep and is forgotten on close`() async {
        let model = FakePage.preview()
        model.draft = "unsent search"
        #expect(await model.prepareForSleep(allowPicture: false) == nil)
        model.close()
        #expect(model.draft.isEmpty)
    }

    @Test func `Leaving a stalled wake releases the picture even on return`() async throws {
        let state = PageRestoration(address: nil, picture: .fixture)
        let model = TabsModel(store: nil) { _ in BrowserModel(engine: FakePage(), restoration: state) }
        defer { model.shutdown() }
        await model.restore(UUID())
        let id = try #require(model.session.selection)
        let first = try #require(model.current as? BrowserModel)
        _ = first.open()
        try #require(first.picture != nil)
        let timeout = Task { await first.expirePicture() }
        model.add()
        timeout.cancel()
        await timeout.value
        model.select(id)
        #expect(model.current === first)
        #expect(first.phase == .loading)
        #expect(first.picture == nil)
    }

    @Test func `Startup ignores Stop and address submissions until the first page finishes`() async throws {
        let model = BrowserModel(engine: WebKitPage())
        defer { model.close() }
        _ = model.open()
        try #require(model.phase == .loading)
        model.perform(.stop)
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.phase == .ready)
        #expect(model.navigation.location == .local)

        let fake = FakePage()
        let browser = BrowserModel(engine: fake)
        defer { browser.close() }
        _ = browser.open()
        #expect(!browser.submit("example.com"))
        #expect(browser.phase == .loading)
        fake.report?(true)
        #expect(browser.submit("example.com"))
    }

    @Test(arguments: [true, false])
    func `The page opens on demand and resets after success or failure`(success: Bool) {
        let engine = FakePage()
        let model = BrowserModel(engine: engine)
        #expect(engine.report == nil)
        #expect(model.phase == .loading)
        let view = model.open()
        #expect(view === model.open())
        engine.report?(success)
        #expect(model.phase == (success ? .ready : .failed))
        model.close()
        model.close()
        #expect(engine.report == nil)
        #expect(model.phase == .loading)
        #expect(view !== model.open())
    }

    /// Turning a checked address back into text once lost the scheme, and with it the question.
    @Test func `A typed HTTP address of a device asks before anything loads`() throws {
        let engine = FakePage()
        let model = BrowserModel(engine: engine)
        _ = model.open()
        engine.report?(true)
        let router = try #require(AddressInput.destination("http://192.168.8.1/"))
        #expect(model.submit(router))
        #expect(model.navigation.httpOffer != nil && model.navigation.failure == .unreachable)
        #expect(model.navigation.location == .empty)
        // An ordinary site opens at once and never gets that question.
        let site = FakePage()
        let other = BrowserModel(engine: site)
        _ = other.open()
        site.report?(true)
        #expect(other.submit(try #require(AddressInput.destination("birds.example"))))
        #expect(other.navigation.httpOffer == nil && other.navigation.location != .empty)
    }
}
