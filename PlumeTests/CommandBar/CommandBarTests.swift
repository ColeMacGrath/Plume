import Foundation
import Security
import Testing
@testable import Plume

/// Checks search privacy and stable navigation with no real service.
@MainActor struct CommandBarTests {
    @Test func `Crowded tabs leave room for one bookmark and one visit from this space`() async throws {
        let space = UUID()
        let window = UUID()
        let store = FakeTabStore()
        let rows = try (1...5).map { number in
            let address = try #require(AddressInput.destination("coast\(number).example"))
            return Tab(address: address)
        }
        try await store.save(TabSession(tabs: rows, selection: rows.first?.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        await tabs.restore(window)
        let mark = LibraryEntry(address: "https://chart.example/", title: "Coast chart")
        let visit = LibraryEntry(address: "https://bay.example/", title: "Coast walk")
        let library = FakeLibraryStore(space: space, samples: [visit, mark], bookmarks: [mark])
        let commands = WindowCommands(tabs: tabs, library: library, space: space)
        let result = await commands.matches("coast")
        #expect(result.map(\.host) == ["coast1.example", "coast2.example", "chart.example", "bay.example"])
        #expect(result.first?.action == .tab(rows[0].id))
        let other = WindowCommands(tabs: tabs, library: library, space: UUID())
        #expect(await other.matches("chart").isEmpty)
        let temporary = TabsModel(store: nil) { _ in FakeTabPage() }
        let isolated = WindowCommands(tabs: temporary, library: library, space: space)
        #expect(await isolated.matches("coast").isEmpty)
        #expect(isolated.service == nil)
    }

    @Test func `In page phrases cannot become suggestions or web submissions`() async {
        let bar = CommandBarModel()
        let fake = FakeSuggestions()
        bar.toggleScope()
        bar.text = "secret phrase"
        await bar.complete(enabled: true, service: fake)
        #expect(bar.rows.isEmpty)
        bar.toggleScope()
        #expect(bar.text.isEmpty)
        await bar.complete(enabled: true, service: fake)
        #expect(await fake.requests.isEmpty)
    }

    @Test func `Suggestions require TLS 1.3 and no shared state`() {
        let config = GoogleSuggestions.configuration()
        #expect(config.tlsMinimumSupportedProtocolVersion == .TLSv13)
        #expect(config.httpCookieStorage == nil)
        #expect(config.urlCredentialStorage == nil)
        #expect(config.urlCache == nil)
    }

    @Test func `Only typed words reach the service`() async throws {
        let model = CommandBarModel()
        let fake = FakeSuggestions()
        for text in [
            "www.example.com", "http" + "s://example.com", "localhost", UUID().uuidString + "@example.invalid",
            "192.0.2.1",
            "www example", "a。b sea", "file///test", "secret", "code 123", "two words?",
        ] {
            model.text = text
            await model.complete(enabled: true, service: fake)
        }
        model.text = "sea star"
        await model.complete(enabled: false, service: fake)
        await model.complete(enabled: true, service: nil)
        let first = Task { await model.complete(enabled: true, service: fake) }
        first.cancel()
        await first.value
        #expect(await fake.requests.isEmpty)
        await model.complete(enabled: true, service: fake)
        let requests = await fake.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        #expect(request.url?.absoluteString == "https://www.google.com/complete/search?output=chrome&q=sea%20star")
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil && request.allHTTPHeaderFields?.isEmpty != false)
        #expect(model.rows.first?.id == "primary")
        #expect(model.move(1))
        #expect(model.text == "sea star")
        model.text = "ocean"
        #expect(model.rows.count == 1 && model.selected == "primary")
    }

    @Test func `A service cannot turn its text into a destination`() {
        let input = Data(#"["sea star",["sea stars","sea stars","bad.example","a\nheader","sea star facts"]]"#.utf8)
        #expect(GoogleSuggestions.parse(input, for: "sea star") == ["sea stars", "sea star facts"])
        #expect(GoogleSuggestions.parse(input, for: "other").isEmpty)
        #expect(GoogleSuggestions.parse(Data(repeating: 32, count: 32_769), for: "sea star").isEmpty)
    }

    @Test func `Local matches precede Google without replacing the typed action`() async {
        let model = CommandBarModel()
        model.text = "sea star"
        await model.complete(enabled: true, service: FakeSuggestions())
        model.local = [
            CommandMatch(
                id: "local", title: "Sea stars", host: "shore.example",
                source: "Tab", symbol: "macwindow", action: .tab(UUID()))
        ]
        #expect(model.rows.map(\.id) == ["primary", "local", "suggestion-sea star habitat"])
    }
}
