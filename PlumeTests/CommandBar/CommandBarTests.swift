import Foundation
import Security
import Testing
@testable import Plume

/// Checks search privacy and stable navigation with no real service.
@MainActor struct CommandBarTests {
    @Test func `History rows reopen distinct searches without tracking fields`() async throws {
        let space = UUID()
        let library = LocalStorage(temporary: true, initialSpace: space)
        let recorder = try #require(LibraryModel(space: space, store: library))
        let base = "https://www.google.com/search"
        for term in ["shore+birds", "C%2B%2B%20%26%20caf%C3%A9"] {
            let url = try #require(URL(string: "\(base)?source=sample&q=\(term)&token=discard#section"))
            recorder.record(try #require(WebAddress(url)), title: "Field guide")
        }
        await recorder.flush()
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        let commands = WindowCommands(tabs: tabs, library: library, space: space)
        let rows = await commands.matches("google")
        let latest = try #require(AddressInput.destination(base + "?q=C%2B%2B%20%26%20caf%C3%A9"))
        let earlier = try #require(AddressInput.destination(base + "?q=shore+birds"))
        #expect(rows.map(\.action) == [.visit(latest), .visit(earlier)])
        #expect(await commands.matches("shore").isEmpty)
    }

    @Test func `A closed pin matches its custom name and saved address without waking until chosen`() async throws {
        let window = UUID()
        let site = try #require(AddressInput.destination("atlas.example/shorebirds"))
        let pin = Tab(address: site, pinned: true, customName: "Field guide", state: .closed)
        let blank = Tab()
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: [pin, blank], selection: blank.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(window)
        let space = UUID()
        let mark = LibraryEntry(address: "https://chart.example/", title: "Field chart")
        let library = FakeLibraryStore(space: space, bookmarks: [mark])
        let commands = WindowCommands(tabs: tabs, library: library, space: space)
        let results = await commands.matches("field")
        #expect(results.map(\.host) == ["atlas.example", "chart.example"])
        #expect(await commands.matches("shorebirds").first?.action == .tab(pin.id))
        #expect(tabs.session.tabs.first?.state == .closed)
        if case .tab(let id) = results.first?.action { tabs.select(id) }
        #expect(tabs.selected?.id == pin.id)
        #expect(tabs.selected?.state == .open)
    }

    @Test(arguments: [Tab.State.open, .asleep, .closed])
    func `A uniquely strong saved match selects a pin but ambiguity and typed addresses stay typed`(state: Tab.State)
        async throws
    {
        let destination = try #require(AddressInput.destination("atlas.example"))
        let pin = Tab(address: destination, pinned: true, customName: "Field guide", state: state)
        let blank = Tab()
        let window = UUID()
        let store = FakeTabStore()
        try await store.save(
            TabSession(tabs: [pin, blank], selection: state == .open ? pin.id : blank.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(window)
        let space = UUID()
        let bookmark = LibraryEntry(address: "https://chart.example/", title: "Field chart")
        let visit = LibraryEntry(address: "https://shore.example/", title: "Field guide")
        let library = FakeLibraryStore(space: space, samples: [visit], bookmarks: [bookmark])
        let commands = WindowCommands(tabs: tabs, library: library, space: space)
        let model = CommandBarModel()
        for query in ["fie", "field", "atlas.example", "example"] {
            model.text = query
            model.installLocal(await commands.matches(query), for: query)
            #expect(model.selected == "primary")
        }
        model.text = "field gu"
        model.installLocal(await commands.matches(model.phrase), for: model.phrase)
        #expect(model.selected == pin.id.uuidString)
        #expect(model.text == "field gu")
        #expect(model.rows.first?.id == "primary")
        #expect(model.move(-1))
        #expect(model.selected == "primary")

        model.text = "field guide"
        let results = await commands.matches(model.phrase)
        #expect(results.first(where: \.preferred)?.action == .tab(pin.id))
        #expect(model.move(1))
        model.installLocal(results, for: model.phrase)
        #expect(model.selected == "primary")
        model.text = "field chart"
        model.installLocal(results, for: "field guide")
        #expect(model.selected == "primary" && model.local.isEmpty)
        model.installLocal(await commands.matches(model.phrase), for: model.phrase)
        #expect(model.rows.first(where: { $0.id == model.selected })?.origin == .bookmark)
        #expect(model.text == "field chart")
        model.toggleScope()
        #expect(model.selected == "primary" && model.rows.isEmpty)
        if state == .closed { #expect(tabs.session.tabs.first?.state == .closed) }
    }

    @Test func `A strong closed pin name selects an already open duplicate destination`() async throws {
        let window = UUID()
        let site = try #require(AddressInput.destination("atlas.example"))
        let pin = Tab(address: site, pinned: true, customName: "Field guide", state: .closed)
        let open = Tab(address: site)
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: [pin, open], selection: open.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(window)
        let commands = WindowCommands(tabs: tabs, library: nil, space: nil)
        let results = await commands.matches("field guide")
        #expect(results.count == 1)
        #expect(results.first?.preferred == true)
        #expect(results.first?.action == .tab(open.id))
        #expect(tabs.session.tabs.first?.state == .closed)
    }

    @Test func `A unique exact pin can rise above several earlier prefix matches`() async throws {
        let window = UUID()
        let pins = try (0..<6).map { index in
            let site = try #require(AddressInput.destination("coast\(index).example"))
            return Tab(
                address: site, pinned: true, customName: index == 5 ? "Gallery" : "Gallery \(index)", state: .closed)
        }
        let blank = Tab()
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: pins + [blank], selection: blank.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(window)
        let commands = WindowCommands(tabs: tabs, library: nil, space: nil)
        let exact = await commands.matches("gallery")
        #expect(exact.first?.action == .tab(pins[5].id))
        #expect(exact.first?.preferred == true)
        let prefix = await commands.matches("gall")
        #expect(prefix.allSatisfy { !$0.preferred })
    }

    @Test func `Duplicate open addresses cannot occupy all the saved pin search slots`() async throws {
        let window = UUID()
        let addresses = try (1...5).map { index in
            try #require(AddressInput.destination("coast\(index).example"))
        }
        let pins = addresses.map { Tab(address: $0, pinned: true, state: .closed) }
        let open = addresses.prefix(4).map { Tab(address: $0) }
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: pins + open, selection: open.first?.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        await tabs.restore(window)
        defer { tabs.shutdown() }
        let space = UUID()
        let libraries: [(any LibraryStore)?] = [nil, FakeLibraryStore(space: space)]
        for library in libraries {
            let commands = WindowCommands(tabs: tabs, library: library, space: space)
            let result = await commands.matches("coast")
            #expect(result.map(\.host) == ["coast1.example", "coast2.example", "coast3.example", "coast5.example"])
            #expect(result.last?.action == .tab(pins[4].id))
        }
        #expect(tabs.session.tabs.filter(\.pinned).allSatisfy { $0.state == .closed })
    }

    @Test func `Open and pinned URLs match the authority and path without query or fragment text`() async throws {
        let window = UUID()
        let firstURL = try #require(URL(string: "https://coast.example/openroute?hiddenquery=value#hiddenfragment"))
        let secondURL = try #require(URL(string: "https://coast.example/pinroute?hiddenquery=value#hiddenfragment"))
        let first = try #require(WebAddress(firstURL))
        let second = try #require(WebAddress(secondURL))
        let pin = Tab(address: second, pinned: true, customName: "Field guide", state: .closed)
        let open = Tab(address: first)
        let store = FakeTabStore()
        try await store.save(TabSession(tabs: [pin, open], selection: open.id), for: window)
        let tabs = TabsModel(store: store) { _ in FakeTabPage() }
        await tabs.restore(window)
        defer { tabs.shutdown() }
        let commands = WindowCommands(tabs: tabs, library: nil, space: nil)
        #expect(await commands.matches("coast.example").count == 2)
        #expect(await commands.matches("openroute").first?.action == .tab(open.id))
        #expect(await commands.matches("pinroute").first?.action == .tab(pin.id))
        #expect(await commands.matches("hiddenquery").isEmpty)
        #expect(await commands.matches("hiddenfragment").isEmpty)
        let space = UUID()
        let bookmark = LibraryEntry(
            address: "https://bay.example/visitroute?hiddenquery=value#hiddenfragment", title: "Bay")
        let library = FakeLibraryStore(space: space, bookmarks: [bookmark])
        let withLibrary = WindowCommands(tabs: tabs, library: library, space: space)
        #expect(await withLibrary.matches("visitroute").first?.host == "bay.example")
        #expect(await withLibrary.matches("hiddenquery").isEmpty)
        #expect(await withLibrary.matches("hiddenfragment").isEmpty)
    }

    /// Hidden parts of newer addresses once filled the list, so an equally good older bookmark went unnoticed.
    @Test(arguments: ["?field=1", "#field"])
    func `A match only in a query or fragment never decides what Return opens`(hidden: String) async throws {
        let tabs = TabsModel(store: FakeTabStore()) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let space = UUID()
        let old = LibraryEntry(address: "https://atlas.example/", title: "Field")
        let new = LibraryEntry(address: "https://coast.example/", title: "Field")
        let between = (0..<40).map { LibraryEntry(address: "https://bay\($0).example/\(hidden)", title: "Bay") }
        for (bookmarks, selected) in [
            ([old] + between + [new], "primary"), (between + [new], "bookmark-" + new.id.uuidString),
        ] {
            let library = FakeLibraryStore(space: space, bookmarks: bookmarks)
            let commands = WindowCommands(tabs: tabs, library: library, space: space)
            let model = CommandBarModel()
            model.text = "Field"
            model.installLocal(await commands.matches(model.phrase), for: model.phrase)
            #expect(model.selected == selected)
        }
        // With more matches than Plume looks at, one of the others could be just as good.
        let weaker = (0..<40).map { LibraryEntry(address: "https://bay\($0).example/", title: "The field \($0)") }
        for (count, selected) in [(31, "bookmark-" + new.id.uuidString), (32, "primary")] {
            let library = FakeLibraryStore(space: space, bookmarks: weaker.prefix(count - 1) + [new])
            let commands = WindowCommands(tabs: tabs, library: library, space: space)
            let results = await commands.matches("field")
            #expect((results.first(where: \.preferred)?.id ?? "primary") == selected)
        }
    }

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
        await bar.complete(service: fake) { true }
        #expect(bar.rows.isEmpty)
        bar.toggleScope()
        #expect(bar.text.isEmpty)
        await bar.complete(service: fake) { true }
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
            await model.complete(service: fake) { true }
        }
        model.text = "sea star"
        await model.complete(service: fake) { false }
        await model.complete(service: nil) { true }
        let first = Task { await model.complete(service: fake) { true } }
        first.cancel()
        await first.value
        #expect(await fake.requests.isEmpty)
        await model.complete(service: fake) { true }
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

    @Test func `Return still works after the highlighted suggestion disappears`() async throws {
        let model = CommandBarModel(), fake = FakeSuggestions()
        model.text = "sea star"
        await model.complete(service: fake) { true }
        try #require(model.move(1) && model.selected.hasPrefix("suggestion-"))
        await model.complete(service: nil) { false }
        #expect(model.remote.isEmpty && model.selected == "primary")
        #expect(model.rows.contains { $0.id == model.selected })
        // A row that is still there keeps the highlight.
        let saved = try #require(CommandMatch.primary("birds.example"))
        let local = CommandMatch(
            id: "tab", title: "Sea star", host: saved.host, source: "", symbol: "macwindow", action: saved.action)
        model.installLocal([local], for: "sea star")
        #expect(model.move(1) && model.selected == "tab")
        await model.complete(service: nil) { false }
        #expect(model.selected == "tab")
    }

    /// Another window can turn suggestions off while this one waits or while an answer is on its way.
    @Test func `Taking back consent stops the request and hides its answer`() async {
        let model = CommandBarModel(), fake = FakeSuggestions()
        var isAllowed = true
        model.text = "sea star"
        let waiting = Task { await model.complete(service: fake) { isAllowed } }
        await Task.yield()
        isAllowed = false
        await waiting.value
        #expect(await fake.requests.isEmpty && model.remote.isEmpty)

        isAllowed = true
        let slow = SlowSuggestions()
        let asking = Task { await model.complete(service: slow) { isAllowed } }
        await slow.asked()
        isAllowed = false
        slow.answer(["sea star habitat"])
        await asking.value
        #expect(model.remote.isEmpty)
        isAllowed = true
        await model.complete(service: fake) { isAllowed }
        #expect(model.remote.map(\.title) == ["sea star habitat"])
    }

    /// Holds one answer back until the test lets it go.
    private final class SlowSuggestions: SearchSuggestions {
        private var reply: CheckedContinuation<[String], Never>?
        private var waiting: CheckedContinuation<Void, Never>?

        func suggestions(for phrase: String) async -> [String] {
            await withCheckedContinuation {
                reply = $0
                waiting?.resume()
                waiting = nil
            }
        }

        func asked() async { if reply == nil { await withCheckedContinuation { waiting = $0 } } }

        func answer(_ values: [String]) {
            reply?.resume(returning: values)
            reply = nil
        }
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
        await model.complete(service: FakeSuggestions()) { true }
        model.local = [
            CommandMatch(
                id: "local", title: "Sea stars", host: "shore.example",
                source: "Tab", symbol: "macwindow", action: .tab(UUID()))
        ]
        #expect(model.rows.map(\.id) == ["primary", "local", "suggestion-sea star habitat"])
    }
}
