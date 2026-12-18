import CoreGraphics
import Foundation
import Observation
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

    @Test func `Only bounded PNG images can become site icons`() async throws {
        let small = Self.small
        // The same pattern at 513 pixels exceeds the dimension limit.
        let wide =
            "iVBORw0KGgoAAAANSUhEUgAAAgEAAAABCAIAAADIG+ofAAAAFklEQVR4nGOQzK8YRaNoFI2iUTQyEQCj/wEfh39+ZAAAAABJRU5ErkJggg=="
        let icon = try #require(await PageDecoration.thumbnail(small))
        #expect(icon.width <= 54 && icon.height <= 54)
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
        #expect(image.width <= 54 && image.height <= 54)
    }

    @Test func `Changing a title leaves the other 299 labels and session untouched`() async throws {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        for _ in 1..<300 { model.add() }
        let labels = model.session.tabs.map { model.decoration(for: $0.id) }
        withObservationTracking {
            _ = model.session
            for label in labels.dropLast() { _ = label.title }
        } onChange: {
            Issue.record("An unrelated label or the tab order changed")
        }
        model.current?.navigation.decoration.rename("New caption")
        #expect(labels.last?.title == "New caption")
    }

    @Test func `Measure ordering three hundred tabs`() async {
        let model = TabsModel(store: nil) { _ in FakeTabPage() }
        defer { model.shutdown() }
        await model.restore(UUID())
        for _ in 1..<300 { model.add() }
        let start = ContinuousClock.now
        for _ in 0..<100 {
            if let first = model.session.tabs.first { model.move(first.id, before: nil, pinned: false) }
        }
        Attachment.record(String(describing: start.duration(to: .now)), named: "100 moves in 300 tabs")
        #expect(model.session.tabs.count == 300)
    }
}
