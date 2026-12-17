import Testing
@testable import Plume

/// Checks the window's presentation independently of WebKit.
@MainActor struct BrowserTests {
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
