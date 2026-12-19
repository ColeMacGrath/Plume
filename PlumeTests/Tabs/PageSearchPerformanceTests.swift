import Foundation
import Testing
@testable import Plume

/// Measures isolated search on loaded documents without including network or setup time.
@MainActor struct PageSearchPerformanceTests {
    @Test func `Five searches cover thirty live pages and leave a sleeper untouched`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        let storage = WebKitStorage()
        let address = try #require(AddressInput.destination("fixture.example"))
        let rows = (0..<31).map { _ in Tab(address: address) }
        try await store.save(TabSession(tabs: rows, selection: rows[0].id), for: window)
        let body = String(repeating: "<p>Rock pools and winter tides.</p>", count: 300)
        let html = """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <body>\(body)<p>Common marker</p><form>secret draft</form></body>
            """
        let model = TabsModel(store: store, delay: .seconds(600)) { state in
            BrowserModel(engine: WebKitPage(storage: storage, restoration: state, simulated: html))
        }
        defer { model.shutdown() }
        await model.restore(window)
        for row in rows.prefix(30) {
            model.select(row.id)
            let browser = try #require(model.current as? BrowserModel)
            _ = browser.open()
            let deadline = ContinuousClock.now + .seconds(10)
            while browser.phase == .loading && .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(browser.phase == .ready)
        }
        let expected = rows.prefix(30).map(\.id)
        try #require(await model.containing("common marker").map(\.id) == expected)
        #expect(await model.containing("secret draft").isEmpty)
        var times: [Duration] = []
        for _ in 0..<5 {
            let start = ContinuousClock.now
            let result = await model.containing("common marker")
            times.append(start.duration(to: .now))
            #expect(result.map(\.id) == expected)
        }
        #expect(model.session.tabs.last?.state == .asleep)
        #expect(model.document(rows[30].id) == nil)
        let ordered = times.sorted()
        Attachment.record(
            "Samples \(times), median \(ordered[2]), range \(ordered[0]) to \(ordered[4])",
            named: "Thirty offline documents")
        #expect(ordered[2] < .milliseconds(500))
    }
}
