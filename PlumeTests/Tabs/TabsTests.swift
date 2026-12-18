import Foundation
import Testing
@testable import Plume

/// Verifies the lifetime and persistence of one window without external websites.
@MainActor struct TabsTests {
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

    @Test func `A new database connection restores pins and explicit window close deletes them`() async throws {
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
        #expect(throws: SavedTabs.Failure.invalid) { try SavedTabs.restore(bytes) }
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
