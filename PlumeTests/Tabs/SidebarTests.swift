import CoreGraphics
import Foundation
import Observation
import Synchronization
import Testing
@testable import Plume

/// Exercises untrusted page decoration and local changes to one window's order.
@MainActor struct SidebarTests {
    @Test func `Drag between sections preserves selection and ignores stale targets`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        await model.restore(UUID())
        defer { model.shutdown() }
        let first = try #require(model.selected?.id)
        model.add()
        let second = try #require(model.selected?.id)
        model.add()
        let third = try #require(model.selected?.id)
        let current = try #require(model.current)
        model.move(second, before: first, pinned: false)
        #expect(model.session.tabs.map(\.id) == [second, first, third])
        model.move(third, before: nil, pinned: true)
        model.move(first, before: third, pinned: true)
        #expect(model.session.tabs.map(\.id) == [first, third, second])
        #expect(model.pinCount == 2)
        #expect(model.current === current)
        let saved = model.session
        model.move(first, before: second, pinned: true)
        model.move(first, before: UUID(), pinned: true)
        model.move(UUID(), before: third, pinned: true)
        #expect(model.session == saved)
        model.close(first)
        #expect(model.session.tabs.first?.state == .closed)
        model.move(first, before: nil, pinned: false)
        #expect(model.pinCount == 2)
        model.togglePin(first)
        #expect(model.session.tabs.map(\.id) == [third, second])
        model.close(second)
        #expect(model.current === current)
        #expect(model.session.tabs.map(\.id) == [third])
        model.togglePin()
        #expect(model.pinCount == 0)
    }

    @Test func `A title is plain bounded text without bidi overrides or line breaks`() {
        let label = PageDecoration()
        label.rename(" \u{202E}Birds\u{2066}\n\u{200B}\u{0000} ")
        #expect(label.title == "Birds")
        label.rename(String(repeating: "\u{0300}", count: 10000))
        #expect(label.title?.unicodeScalars.count == 160)
        label.rename("\n\u{2028}")
        #expect(label.title == nil)
    }

    // Constant pixels in a single row, 96 pixels wide.
    private static let small =
        "iVBORw0KGgoAAAANSUhEUgAAAGAAAAABCAIAAACuUjyQAAAAD0lEQVR4nGOQzK8YRXgQABCrYAEp87RfAAAAAElFTkSuQmCC"

    @Test func `The sidebar and restored pin share a short name without changing their authority`() {
        let site = "www.garden.example"
        for title in [nil, site, "https://www.garden.example/path", "Garden"] {
            let pin = ShelfPin(id: UUID(), title: title, site: site, image: nil, open: false)
            #expect(pin.name == "Garden")
            #expect(PageDecoration.caption(title: title, site: site) == pin.name)
            #expect(pin.site == site)
        }
        #expect(PageDecoration.caption(title: "Notes", site: site) == "Notes")
        #expect(PageDecoration.caption(title: nil, site: "garden.example.other") == "garden.example.other")
    }

    /// The first line of the address card is the page’s own text and must never read as another site or a lock.
    @Test(arguments: [
        ("Winter in the tide pools", "Winter in the tide pools"), ("Version 2.4.1 at 10.30", "Version 2.4.1 at 10.30"),
        ("Notes on garden.example", "Notes on garden.example"), ("www.garden.example news", "www.garden.example news"),
        ("bank.example", "Garden"), ("Sign in to bank.example", "Garden"), ("BANK.EXAMPLE – sign in", "Garden"),
        ("evilgarden.example", "Garden"), ("login.garden.example", "Garden"), ("bank\u{3002}example", "Garden"),
        ("bank\u{FF0E}example", "Garden"), ("bánk.example", "Garden"), ("\u{1F512} Secure", "Garden"),
        ("\u{1F510}Garden", "Garden"), ("bank\u{2024}example", "Garden"), ("bank\u{FE52}example", "Garden"),
        ("bank\u{200B}.example", "Garden"), ("bank.\u{FE0F}example", "Garden"),
        ("ba\u{00AD}nk.\u{034F}example", "Garden"),
        ("Family \u{1F468}\u{200D}\u{1F469} photos", "Family \u{1F468}\u{200D}\u{1F469} photos"),
    ])
    func `The address card replaces a title that claims an address or a lock`(title: String, shown: String) {
        #expect(PageDecoration.cardTitle(title, site: "www.garden.example") == shown)
        // A port is part of the identity, so the site’s name keeps it.
        let ported = shown == "Garden" ? "garden.example:8443" : shown
        #expect(PageDecoration.cardTitle(title, site: "www.garden.example:8443") == ported)
        #expect(PageDecoration.cardTitle(nil, site: "www.garden.example") == "Garden")
    }

    /// Tiles stand beside each other, so their sides decide.
    ///
    /// In one column the top and bottom do.
    @Test func `A dragged tab lands before or after a pinned tile from its sides`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        await model.restore(UUID())
        defer { model.shutdown() }
        let pin = try #require(model.selected?.id)
        model.togglePin(pin)
        model.add()
        let moved = try #require(model.selected)
        let frame = CGRect(x: 100, y: 100, width: 50, height: 46)
        func zone(_ x: CGFloat, _ y: CGFloat, tiled: Bool) -> SidebarDrop.Zone? {
            model.tiled = tiled
            model.rowFrames = [pin: frame]
            model.dragRow(moved, at: CGPoint(x: x, y: y))
            return model.rowDrop?.zone
        }
        #expect(zone(104, 123, tiled: true) == .before)
        #expect(zone(146, 123, tiled: true) == .after)
        #expect(zone(125, 102, tiled: true) == .join)
        #expect(zone(104, 123, tiled: false) == .join)
        #expect(zone(125, 102, tiled: false) == .before)
        #expect(zone(125, 144, tiled: false) == .after)
        #expect(zone(400, 123, tiled: true) == nil)
    }

    @Test func `A dragged tab reaches the page only past the sidebar’s real edge`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        await model.restore(UUID())
        defer { model.shutdown() }
        let source = try #require(model.selected)
        model.add()
        model.splitTarget = CGRect(x: 0, y: 0, width: 1000, height: 600)
        model.sidebarEdge = 320
        model.dragRow(source, at: CGPoint(x: 300, y: 300))
        #expect(model.landing == nil)
        model.dragRow(source, at: CGPoint(x: 340, y: 300))
        #expect(model.landing != nil)
        model.sidebarEdge = Theme.rail
        model.dragRow(source, at: CGPoint(x: 90, y: 300))
        #expect(model.landing != nil)
    }

    @Test func `An icon fallback uses the page name and skips www on untitled pages`() {
        let site = "www.garden.example"
        #expect(PageDecoration.initial(title: "(3) Érables", site: site) == "É")
        #expect(PageDecoration.initial(title: "花", site: site) == "花")
        #expect(PageDecoration.initial(title: nil, site: site) == "G")
        #expect(PageDecoration.initial(title: site, site: site) == "G")
        #expect(PageDecoration.initial(title: nil, site: nil) == nil)
        let pin = ShelfPin(id: UUID(), title: "Notes", site: site, image: nil, open: true)
        #expect(pin.initial == "N")
    }

    @Test func `Only an ordinary pin restores a local thumbnail and export omits it`() async throws {
        let store = FakeTabStore()
        let window = UUID()
        let site = try #require(AddressInput.destination("garden.example"))
        let pin = Tab(address: site, pinned: true, state: .closed)
        let blank = Tab()
        try await store.save(TabSession(tabs: [pin, blank], selection: blank.id), for: window)
        let first = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        await first.restore(window)
        let icon = try #require(await PageDecoration.thumbnail(Self.small))
        first.decoration(for: pin.id).reuse(icon)
        await first.flush()
        let saved = try #require(try await store.load(window))
        let png = try #require(saved.tabs.first?.pinIcon)
        #expect(png.count <= 4096)
        let export = try JSONEncoder().encode(SavedTabs(saved))
        #expect(try SavedTabs.restore(export).tabs.first?.pinIcon == nil)
        first.shutdown()
        let second = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        await second.restore(window)
        defer { second.shutdown() }
        let badge = second.decoration(for: pin.id)
        let deadline = ContinuousClock.now + .seconds(5)
        while badge.icon == nil, .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(badge.icon?.width == 96)
        #expect(second.current == nil)
        second.togglePin(pin.id)
        await second.flush()
        #expect(try await store.load(window)?.tabs.map(\.id) == [blank.id])
        let temporary = TabsModel(store: nil) { _ in FakeTabPage() }
        await temporary.restore(UUID())
        defer { temporary.shutdown() }
        let id = try #require(temporary.selected?.id)
        temporary.togglePin(id)
        temporary.decoration(for: id).reuse(icon)
        await temporary.flush()
        #expect(temporary.selected?.pinIcon == nil)
    }

    @Test func `A space reuses only fresh icons with the same authority`() async throws {
        let cache = SiteIcon()
        let now = ContinuousClock.now
        let image = try #require(await PageDecoration.thumbnail(Self.small))
        cache.insert(image, for: "a.example", path: "/favicon.ico", seconds: 86400, now: now)
        #expect(cache.entry(for: "a.example", now: now)?.image === image)
        #expect(cache.entry(for: "a.example:8443", now: now) == nil)
        #expect(SiteIcon().entry(for: "a.example", now: now) == nil)
        #expect(cache.entry(for: "a.example", now: now + .seconds(900)) == nil)
        cache.insert(image, for: "a.example", path: "/favicon.ico", seconds: 0, now: now)
        #expect(cache.entry(for: "a.example", now: now) == nil)
        cache.insert(image, for: "a.example", path: "/favicon.ico", seconds: 1, now: now)
        for index in 0..<64 {
            cache.insert(image, for: String(index) + ".example", path: "/favicon.ico", seconds: 60, now: now)
        }
        #expect(cache.entry(for: "a.example", now: now) == nil)
    }

    @Test func `Large icons share the original cache byte budget`() throws {
        let context = unsafe CGContext(
            data: nil, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 448,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let image = try #require(context?.makeImage())
        let cache = SiteIcon()
        let now = ContinuousClock.now
        for index in 0..<15 {
            cache.insert(image, for: "\(index).example", path: "/icon.png", seconds: index + 1, now: now)
        }
        #expect(cache.entry(for: "0.example", now: now) == nil)
        #expect(cache.entry(for: "1.example", now: now)?.image === image)
        #expect(cache.entry(for: "14.example", now: now)?.image === image)
    }

    @Test func `An icon container must describe its actual frames`() async throws {
        // ImageIO expects a square icon. This is a 16 by 16 solid teal RGBA PNG.
        let square =
            "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAYAAAAf8/9hAAAAGUlEQVR4nGNQzS/4TwlmGDVg1IBRA4aLAQARywMf+RRT2AAAAABJRU5ErkJggg=="
        let pixels = try #require(Data(base64Encoded: square))
        var file = Data([0, 0, 1, 0, 1, 0, 16, 16, 0, 0, 1, 0, 32, 0, UInt8(pixels.count), 0, 0, 0, 22, 0, 0, 0])
        file.append(pixels)
        let icon = try #require(await PageDecoration.thumbnail(file.base64EncodedString()))
        #expect(icon.width == 16 && icon.height == 16)
        for count: UInt8 in [0, 2, 9] {
            file[4] = count
            #expect(await PageDecoration.thumbnail(file.base64EncodedString()) == nil)
        }
    }

    @Test func `Only bounded PNG and icon data can become site icons`() async throws {
        let small = Self.small
        // The same pattern at 513 pixels exceeds the dimension limit.
        let wide =
            "iVBORw0KGgoAAAANSUhEUgAAAgEAAAABCAIAAADIG+ofAAAAFklEQVR4nGOQzK8YRaNoFI2iUTQyEQCj/wEfh39+ZAAAAABJRU5ErkJggg=="
        let icon = try #require(await PageDecoration.thumbnail(small))
        #expect(icon.width == 96 && icon.height == 1)
        for data in [wide, String(repeating: "A", count: 65537), "not a picture", "PHN2Zz48L3N2Zz4="] {
            #expect(await PageDecoration.thumbnail(data) == nil)
        }
        let label = PageDecoration()
        label.display(small)
        label.clear()
        await Task.yield()
        #expect(label.icon == nil)
    }

    @Test func `The sidebar reads a simulated document without fetching a site icon`() async throws {
        let address = try #require(AddressInput.destination("garden.example"))
        let html = """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:">
            <title>Garden&#x202E; notes</title>
            <link rel="icon" href="data:image/png;base64,\(Self.small)">
            """
        let page = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { page.close() }
        let badge = page.status.decoration
        var ready = false
        _ = page.open { ready = $0 }
        let deadline = ContinuousClock.now + .seconds(10)
        while (!ready || badge.icon == nil) && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(badge.title == "Garden notes")
        let image = try #require(badge.icon)
        #expect(image.width == 96 && image.height == 1)
    }

    @Test func `Changing a title leaves the other 299 labels and session untouched`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        for _ in 1..<300 { model.add() }
        let labels = model.session.tabs.map { model.decoration(for: $0.id) }
        let invalidated = Mutex(false)
        withObservationTracking {
            _ = model.session
            for label in labels.dropLast() { _ = label.title }
        } onChange: {
            invalidated.withLock { $0 = true }
        }
        model.current?.navigation.decoration.rename("New caption")
        #expect(labels.last?.title == "New caption")
        // Closing a private model deliberately clears its session after this observation.
        #expect(!invalidated.withLock { $0 }, "An unrelated label or the tab order changed")
    }

    @Test func `Measure ordering three hundred tabs`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        for _ in 1..<300 { model.add() }
        let before = model.session.tabs.map(\.id)
        let selected = try #require(model.session.selection)
        var moved = 0
        let start = ContinuousClock.now
        for _ in 0..<100 {
            if let first = model.session.tabs.first, model.move(first.id, before: nil, pinned: false) { moved += 1 }
        }
        let elapsed = start.duration(to: .now)
        // A hundred refused moves would be fast too, so the time counts only with the right order.
        try #require(moved == 100)
        try #require(model.session.tabs.map(\.id) == Array(before[100...] + before[..<100]))
        #expect(model.session.selection == selected)
        // Moving the last tab to the end changes nothing, and says so.
        #expect(!model.move(before[99], before: nil, pinned: false))
        Attachment.record(String(describing: elapsed), named: "100 moves in 300 tabs")
    }
}
