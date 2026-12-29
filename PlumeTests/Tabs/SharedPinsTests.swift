import CoreGraphics
import Foundation
import Testing
@testable import Plume

/// Checks that the windows of one space show the same pins, while each keeps its own open tabs.
@MainActor final class SharedPinsTests {
    private let store = FakeTabStore()
    private let key = "test-shared-pins-" + UUID().uuidString
    private lazy var registry = WindowSessions(key: key, store: store)
    private var opened: [TabsModel] = []

    isolated deinit {
        for tabs in opened { tabs.shutdown() }
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func window() -> TabsModel {
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        opened.append(tabs)
        return tabs
    }

    /// Opens a window the way the app does.
    private func open(_ registry: WindowSessions? = nil, fresh: Bool = true, id: UUID? = nil) async -> TabsModel {
        let registry = registry ?? self.registry, tabs = window()
        await registry.finishClosing()
        await registry.restore(tabs, as: registry.attach(id, tabs: tabs), fresh: fresh)
        return tabs
    }

    private func close(_ tabs: TabsModel) async {
        registry.detach(tabs)
        // Retiring an older copy starts another write.
        repeat {
            await registry.finishClosing()
        } while UserDefaults.standard.stringArray(forKey: key)?.contains(where: { $0.hasPrefix("-") }) == true
    }

    /// Quits and starts again with what was saved.
    private func relaunch() async {
        await registry.closeForQuit()
        registry = WindowSessions(key: key, store: store)
    }

    private func pin(_ site: String, name: String? = nil, id: UUID = UUID()) throws -> Tab {
        let address = try #require(AddressInput.destination(site))
        return Tab(id: id, address: address, pinned: true, customName: name, state: .closed)
    }

    /// Saves windows as an older version did, each with its own pins.
    private func save(_ windows: [[Tab]]) async throws -> [UUID] {
        let ids = windows.map { _ in UUID() }
        for (id, tabs) in zip(ids, windows) {
            try await store.save(TabSession(tabs: tabs, selection: nil), for: id)
        }
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: key)
        return ids
    }

    private func visit(_ site: String, in tabs: TabsModel) throws -> UUID {
        let address = try #require(AddressInput.destination(site))
        if tabs.selected?.address != nil || tabs.selected?.pinned == true { tabs.add() }
        try #require(tabs.visitFromStart(address))
        tabs.current?.navigation.location = .web(address, secure: true)
        return try #require(tabs.selected?.id)
    }

    private func sites(_ tabs: TabsModel) -> [String?] {
        tabs.session.tabs.filter(\.pinned).map { $0.savedAddress?.authority }
    }

    // MARK: Windows that are open

    @Test(arguments: [112, 192])
    func restoreCustomPictures(side: Int) async throws {
        let icon = try #require(await FakeSite.artwork(1))
        let thumbnail = try #require(icon.compact)
        let picture = side == 192 ? icon : thumbnail.restoringDetail(Data(repeating: 255, count: 112 * 112 * 4))
        let pins = try (0..<10).map { index in
            var tab = try pin("site\(index).example")
            tab.artwork = picture
            return tab
        }
        let start = ContinuousClock.now
        _ = try await save([pins])
        let saved = ContinuousClock.now
        let tabs = await open()
        let ready = ContinuousClock.now
        await tabs.waitForPictures()
        let end = ContinuousClock.now
        Attachment.record(
            "Save \(saved - start), restore \(ready - saved), finish pictures \(end - ready)",
            named: "Ten \(side) pixel icons")
        #expect(tabs.session.tabs.compactMap { $0.artwork?.image.width } == Array(repeating: side, count: 10))
        #expect(tabs.current == nil)
    }

    @Test func sharperSharedPins() async throws {
        let first = await open(), second = await open()
        let id = try visit("birds.example", in: first)
        first.togglePin()
        let current = try #require(first.session.tabs.first { $0.id == id })
        let data = try JSONEncoder().encode(Data(repeating: 255, count: 32 * 32 * 4))
        let compact = try JSONDecoder().decode(PinArtwork.self, from: data)
        #expect(first.customize(current, name: "Birds", artwork: compact))
        let old = try await registry.syncedPins()
        var incoming = old
        let index = try #require(incoming.firstIndex { $0.id == id })
        incoming[index].artwork = compact.restoringDetail(Data(repeating: 255, count: 112 * 112 * 4))
        try await registry.receivePins(incoming, replacing: old)
        let third = await open()
        for window in [first, second, third] {
            #expect(window.session.tabs.first { $0.id == id }?.artwork?.image.width == 112)
        }
        #expect(first.selected?.id == id && second.current == nil && third.current == nil)
        let upgraded = try await registry.syncedPins()
        try await registry.receivePins(old, replacing: upgraded)
        #expect(first.session.tabs.first { $0.id == id }?.artwork?.image.width == 112)

        let pixels = Data(repeating: 255, count: 192 * 192 * 4)
        let packed = try (pixels as NSData).compressed(using: .lzfse) as Data
        incoming[index].artwork = compact.restoring(detail: nil, packed: packed)
        try await registry.receivePins(incoming, replacing: upgraded)
        for window in [first, second, third] {
            await window.waitForPictures()
            #expect(window.session.tabs.first { $0.id == id }?.artwork?.image.width == 192)
        }
        await relaunch()
        let reopened = await open()
        await reopened.waitForPictures()
        #expect(reopened.session.tabs.first { $0.id == id }?.artwork?.image.width == 192)
        #expect(reopened.current == nil)
        var renamed = incoming
        renamed[index].customName = "Birdwatching"
        try await registry.receivePins(renamed, replacing: incoming)
        #expect(reopened.session.tabs.first { $0.id == id }?.artwork?.image.width == 192)
    }

    @Test func `A new window shows every pin of the first one, closed and on the start page`() async throws {
        let first = await open()
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        let garden = try visit("garden.example", in: first)
        first.togglePin()
        let second = await open()
        #expect(sites(second) == ["birds.example", "garden.example"])
        #expect(second.session.tabs.map(\.id) == [birds, garden])
        #expect(second.session.tabs.allSatisfy { $0.state == .closed })
        #expect(second.current == nil && second.session.selection == nil)
        // The first window keeps its pages.
        #expect(first.selected?.id == garden && first.session.tabs.allSatisfy { $0.state == .open })
    }

    @Test func `A pin made, renamed, moved or removed anywhere changes in every window`() async throws {
        let first = await open(), second = await open(), third = await open()
        var changes = 0
        registry.pinUpdate = { changes += 1 }
        let birds = try visit("birds.example", in: second)
        second.togglePin()
        #expect([first, second, third].map(sites) == Array(repeating: ["birds.example"], count: 3))
        let garden = try visit("garden.example", in: third)
        third.togglePin()
        #expect(first.move(garden, before: birds, pinned: true))
        #expect([first, second, third].map(sites) == Array(repeating: ["garden.example", "birds.example"], count: 3))
        let original = try #require(first.session.tabs.first { $0.id == garden })
        #expect(first.customize(original, name: "Beds", artwork: nil))
        #expect([second, third].allSatisfy { $0.session.tabs.first { $0.id == garden }?.customName == "Beds" })
        // One call for each change, so sync runs once and windows never answer each other.
        #expect(changes == 4)
        first.togglePin(garden)
        #expect(changes == 5)
        #expect(sites(first) == ["birds.example"] && sites(second) == ["birds.example"])
        // The third window has the page open, so it stays as an ordinary tab.
        let released = try #require(third.session.tabs.first { $0.id == garden })
        #expect(!released.pinned && released.state == .open && released.customName == nil)
        #expect(third.selected?.id == garden && third.current != nil)
        // Pinning it again makes it the same pin everywhere.
        third.togglePin(garden)
        #expect([first, second, third].map(sites) == Array(repeating: ["birds.example", "garden.example"], count: 3))
    }

    @Test func `Opening, leaving and closing a pinned page stays in its window`() async throws {
        let first = await open()
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        let second = await open()
        second.select(birds)
        let away = try #require(AddressInput.destination("store.example/cart"))
        second.current?.navigation.location = .web(away, secure: true)
        #expect(second.selected?.address == away && second.selected?.savedAddress?.authority == "birds.example")
        #expect(first.selected?.address?.authority == "birds.example")
        first.close(birds)
        #expect(first.session.tabs.first { $0.id == birds }?.state == .closed)
        #expect(second.selected?.id == birds && second.selected?.state == .open)
        // An edit elsewhere leaves the page that is open here where it is.
        let original = try #require(first.session.tabs.first { $0.id == birds })
        let nest = try #require(Tab.pinDestination("nests.example"))
        #expect(first.customize(original, name: "", artwork: nil, address: nest))
        #expect(second.selected?.address == away && second.selected?.savedAddress == nest)
        #expect(second.pair == nil && second.current != nil)
    }

    @Test func `A pin that learns its icon shows it in the other windows without starting sync`() async throws {
        let first = await open(), second = await open()
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        var changes = 0
        registry.pinUpdate = { changes += 1 }
        let image = try #require(picture)
        first.decoration(for: birds).reuse(image)
        await first.flush()
        #expect(first.session.tabs.first?.pinIcon != nil)
        #expect(second.session.tabs.first { $0.id == birds }?.pinIcon == first.session.tabs.first?.pinIcon)
        #expect(changes == 0)
        let third = await open()
        #expect(third.session.tabs.first?.pinIcon == first.session.tabs.first?.pinIcon)
    }

    @Test func `An empty tab that was pinned reaches other windows once it has an address`() async throws {
        let first = await open(), second = await open()
        first.togglePin()
        #expect(first.pinCount == 1 && sites(second).isEmpty)
        let address = try #require(AddressInput.destination("birds.example"))
        try #require(first.visitFromStart(address))
        first.current?.navigation.location = .web(address, secure: true)
        #expect(sites(first) == ["birds.example"] && sites(second) == ["birds.example"])
    }

    @Test func `A full window keeps its tabs and never removes the pins it can’t show`() async throws {
        let first = await open(), second = await open()
        let address = try #require(AddressInput.destination("birds.example"))
        while second.session.tabs.count < TabSession.limit {
            _ = try #require(second.openTab(address, selecting: false))
        }
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        #expect(second.session.tabs.count == TabSession.limit && second.pinCount == 0)
        // A pin made in the full window must not push the other one out.
        let own = try #require(second.session.tabs.last?.id)
        second.togglePin(own)
        #expect(Set(first.session.tabs.filter(\.pinned).map(\.id)) == [birds, own])
        #expect(second.session.tabs.count == TabSession.limit)
    }

    @Test func `One change reaches ten busy windows without a pause`() async throws {
        for index in 0..<10 {
            let tabs = await open()
            if index == 0 { #expect(tabs.showPins(try (0..<200).map { try pin("site\($0).example") })) }
            let address = try #require(AddressInput.destination("birds.example"))
            for _ in 0..<100 { _ = try #require(tabs.openTab(address, selecting: false)) }
            if index == 0 { tabs.pinsChanged?() }
        }
        let first = try #require(opened.first), page = try #require(first.session.tabs.last)
        #expect(opened.allSatisfy { $0.pinCount == 200 })
        let elapsed = ContinuousClock().measure { first.togglePin(page.id) }
        #expect(opened.allSatisfy { $0.pinCount == 201 })
        Attachment.record(String(describing: elapsed), named: "201 pins in 10 windows")
        // Debug code on a busy Mac needs up to 50 ms. Work that grows with the square of the tabs takes far longer.
        #expect(elapsed < .milliseconds(500))
    }

    @Test func `Private windows never take part`() async throws {
        let first = await open()
        let secret = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        await secret.restore(UUID())
        defer { secret.shutdown() }
        _ = try visit("birds.example", in: first)
        first.togglePin()
        #expect(!secret.showPins(first.sharedPins) && secret.pinCount == 0)
        _ = try visit("garden.example", in: secret)
        secret.togglePin()
        #expect(sites(first) == ["birds.example"])
    }

    // MARK: Closing and starting again

    @Test func `The pins outlive any window, whichever closes first`() async throws {
        let first = await open(), second = await open()
        _ = try visit("birds.example", in: first)
        first.togglePin()
        await close(first)
        #expect(sites(second) == ["birds.example"])
        _ = try visit("garden.example", in: second)
        second.togglePin()
        await close(second)
        // The older copy of the first window is gone. It would bring a removed pin back later.
        #expect(WindowRegistry(UserDefaults.standard.stringArray(forKey: key) ?? []).available.count == 1)
        let next = await open()
        #expect(sites(next) == ["birds.example", "garden.example"])
        await relaunch()
        let restored = await open()
        #expect(sites(restored) == ["birds.example", "garden.example"])
    }

    @Test func `A removed last pin never comes back from an older window`() async throws {
        let first = await open(), second = await open()
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        await close(second)
        first.togglePin(birds)
        await close(first)
        let next = await open()
        #expect(sites(next).isEmpty)
        await relaunch()
        let restored = await open()
        #expect(sites(restored).isEmpty)
    }

    @Test func `A window that closes before its tabs are loaded loses nothing`() async throws {
        _ = try await save([[pin("birds.example")]])
        let tabs = window()
        _ = registry.attach(nil, tabs: tabs)
        registry.detach(tabs)
        let next = await open()
        #expect(sites(next) == ["birds.example"])
        let early = window()
        _ = registry.attach(nil, tabs: early)
        await relaunch()
        let restored = await open()
        #expect(sites(restored) == ["birds.example"])
    }

    @Test func `After a crash the open windows count, not an older closed one`() async throws {
        let first = await open(fresh: false), second = await open(fresh: false)
        let birds = try visit("birds.example", in: first)
        first.togglePin()
        await close(second)
        first.togglePin(birds)
        _ = try visit("garden.example", in: first)
        first.togglePin()
        await first.flush()
        let next = WindowSessions(key: key, store: store)
        let restored = await open(next)
        #expect(sites(restored) == ["garden.example"])
    }

    // MARK: Windows of older versions

    @Test func `Separate lists join once, without repeating the same site`() async throws {
        let birds = try pin("birds.example"), again = try pin("birds.example")
        let named = try pin("nests.example", name: "Nests"), plain = try pin("nests.example")
        let garden = try pin("garden.example")
        let ids = try await save([[birds, plain], [again, garden, named]])
        let first = await open(id: ids[1]), second = await open(id: ids[0])
        #expect(sites(first) == ["birds.example", "nests.example", "garden.example"])
        #expect(first.sharedPins == second.sharedPins)
        // Every device keeps the same one of two equal pins, and always the one with a chosen name.
        let kept = try #require([birds, again].min { $0.id.uuidString < $1.id.uuidString })
        #expect(first.session.tabs.map(\.id) == [kept.id, named.id, garden.id])
        #expect(first.session.tabs[1].customName == "Nests")
        // From now on a removed pin stays away, although an older window could still have it.
        first.togglePin(garden.id)
        await close(first)
        await relaunch()
        let restored = await open()
        #expect(sites(restored) == ["birds.example", "nests.example"])
    }

    @Test func `Equal pins of one window and different names both stay`() throws {
        let one = TabSession(tabs: [try pin("birds.example"), try pin("birds.example")], selection: nil)
        #expect(try TabSession.merging([one]).count == 2)
        let left = TabSession(tabs: [try pin("birds.example", name: "Left")], selection: nil)
        let right = TabSession(tabs: [try pin("birds.example", name: "Right")], selection: nil)
        #expect(try TabSession.merging([left, right]).map(\.customName) == ["Left", "Right"])
        #expect(try TabSession.merging([left, left]).count == 1)
        #expect(try TabSession.merging([]).isEmpty)
        let many = try (0..<600).map { try pin("site\($0).example") }
        let more = try (600..<1200).map { try pin("site\($0).example") }
        #expect(throws: LocalStorage.Failure.invalid) {
            try TabSession.merging([many, more].map { TabSession(tabs: $0, selection: nil) })
        }
    }

    @Test func `A window that can’t be read keeps the saved lists apart and retries later`() async throws {
        let ids = try await save([[pin("birds.example")], [pin("garden.example")]])
        await store.failReads(2)
        let broken = await open(id: ids[1])
        #expect(broken.storageFailed && broken.pinCount == 0)
        // The next window reads both lists, and the first one receives them too.
        let next = await open(id: ids[0])
        #expect(sites(next) == ["birds.example", "garden.example"])
        #expect(sites(broken) == ["birds.example", "garden.example"])
        #expect(try await store.load(ids[1]) != nil)
    }

    /// Storage that fails for a moment must not look like a window without pins.
    @Test(arguments: [true, false], [true, false])
    func `A window that can’t be read keeps its tabs and pins through closing`(quits: Bool, second: Bool) async throws {
        let ids = try await save([[pin("birds.example")]])
        await store.failReads(2)
        let broken = await open(id: ids[0])
        try #require(broken.unreadable && broken.pinCount == 0)
        if second { try #require(await open().storageFailed == false) }
        if quits { await relaunch() } else { await close(broken) }
        #expect(try await store.load(ids[0])?.closedPins.count == 1)
        if !quits { await relaunch() }
        // A pending cleanup at the next start leaves it alone too.
        await registry.finishClosing()
        let reopened = await open()
        #expect(sites(reopened) == ["birds.example"])
        #expect(try await registry.syncedPins().map(\.address) == ["https://birds.example"])
    }

    @Test(arguments: [true, false])
    func `A window whose last write fails brings back its pins but no closed tab`(quits: Bool) async throws {
        let tabs = await open()
        _ = try visit("birds.example", in: tabs)
        tabs.togglePin()
        _ = try visit("secret.example", in: tabs)
        await tabs.flush()
        let id = try #require(WindowRegistry(saved: UserDefaults.standard.object(forKey: key)).available.first)
        try #require(await store.load(id)?.tabs.count == 2)
        await store.failWrites(2)
        if quits { await registry.closeForQuit() } else { registry.detach(tabs); await registry.finishClosing() }
        // Even while nothing can be written, no list calls the window empty.
        let list = WindowRegistry(saved: UserDefaults.standard.object(forKey: key))
        #expect(list.available == [id] && list.pinsOnly == [id] && list.pendingDeletion.isEmpty)
        await store.failWrites(1)
        let next = WindowSessions(key: key, store: store)
        let restored = await open(next, fresh: false)
        #expect(sites(restored) == ["birds.example"] && restored.session.tabs.count == 1)
        #expect(try await store.load(id)?.tabs.count == 1)
        #expect(WindowRegistry(saved: UserDefaults.standard.object(forKey: key)).pinsOnly.isEmpty)
    }

    @Test(arguments: [nil, [String](), ["damaged"], 7] as [(any Sendable)?])
    func `A lost list of windows is found again in storage`(value: (any Sendable)?) async throws {
        _ = try await save([[pin("birds.example")], [pin("garden.example")]])
        UserDefaults.standard.set(value, forKey: key)
        // The first answer fails, and nothing may take the shortened list for a complete one.
        await store.failReads(1)
        registry = WindowSessions(key: key, store: store)
        await registry.finishClosing()
        await #expect(throws: (any Error).self) {
            await store.failReads(1)
            _ = try await registry.syncedPins()
        }
        registry = WindowSessions(key: key, store: store)
        let tabs = await open()
        #expect(Set(sites(tabs)) == ["birds.example", "garden.example"])
        #expect(!WindowRegistry(saved: UserDefaults.standard.object(forKey: key)).isLost)
    }

    @Test func `Windows that open at the same moment agree`() async throws {
        let ids = try await save([[pin("birds.example")], [pin("garden.example")], []])
        async let a = open(id: ids[0]), b = open(id: ids[1]), c = open(id: nil)
        let windows = await [a, b, c]
        #expect(windows.map(sites) == Array(repeating: ["birds.example", "garden.example"], count: 3))
    }

    /// A small drawn picture, without a file.
    private var picture: CGImage? {
        let context = unsafe CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.6, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        return context?.makeImage()
    }
}
