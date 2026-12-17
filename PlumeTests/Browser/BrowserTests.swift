import AppKit
import Testing
@testable import Plume

/// Checks the window's presentation independently of WebKit.
@MainActor struct BrowserTests {
    @Test func `An unsent address prevents sleep and is forgotten on close`() async {
        let model = FakePage.preview()
        model.draft = "unsent search"
        #expect(await model.prepareForSleep(allowPicture: false) == nil)
        model.close()
        #expect(model.draft.isEmpty)
    }

    @Test func `Leaving a stalled wake releases the picture even on return`() async throws {
        let state = PageRestoration(address: nil, picture: NSImage())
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
}
