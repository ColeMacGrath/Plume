import Foundation
import Testing
@testable import Plume

/// Checks a pin's saved address after an edit in this window or on another Mac.
@MainActor struct PinEditingTests {
    private func window(_ pins: [Tab], store: (any TabStore)? = FakeTabStore()) async throws -> TabsModel {
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        if store != nil { try tabs.applyPins(managed: [], incoming: pins) }
        return tabs
    }

    @Test func `A closed pin goes to its new address and keeps the chosen name`() async throws {
        let birds = try #require(Tab.pinDestination("birds.example"))
        let garden = try #require(Tab.pinDestination("https://garden.example/today"))
        let pin = Tab(address: birds, pinned: true, pinTitle: "Birds", pinIcon: Data([1]), state: .closed)
        let tabs = try await window([pin])
        defer { tabs.shutdown() }
        #expect(tabs.customize(pin, name: "", artwork: nil, address: garden))
        let moved = try #require(tabs.session.tabs.first { $0.id == pin.id })
        #expect(moved.address == garden && moved.pinHome == nil && moved.state == .closed)
        // The old site's name and picture must not stand for the new one.
        #expect(moved.pinCaption == "Garden" && moved.pinIcon == nil)
        #expect(!tabs.customize(pin, name: "Late", artwork: nil, address: birds))
        #expect(tabs.customize(moved, name: "Mine", artwork: nil, address: birds))
        #expect(tabs.session.tabs.first { $0.id == pin.id }?.pinCaption == "Mine")
    }

    @Test func `An open page stays where it is until the pin opens again`() async throws {
        let birds = try #require(Tab.pinDestination("birds.example"))
        let garden = try #require(Tab.pinDestination("garden.example"))
        let pin = Tab(address: birds, pinned: true, state: .closed)
        let tabs = try await window([pin])
        defer { tabs.shutdown() }
        tabs.select(pin.id)
        let open = try #require(tabs.selected)
        #expect(tabs.customize(open, name: "", artwork: nil, address: garden))
        #expect(tabs.selected?.address == birds && tabs.selected?.savedAddress == garden)
        tabs.close(pin.id)
        #expect(tabs.session.tabs.first { $0.id == pin.id }?.address == garden)
    }

    @Test func `Another Mac can change the address of a pin that is open here`() async throws {
        let birds = try #require(Tab.pinDestination("birds.example"))
        let garden = try #require(Tab.pinDestination("garden.example"))
        let pin = Tab(address: birds, pinned: true, state: .closed)
        let tabs = try await window([pin])
        defer { tabs.shutdown() }
        tabs.select(pin.id)
        let incoming = Tab(id: pin.id, address: garden, pinned: true, state: .closed)
        try tabs.applyPins(managed: [pin.id], incoming: [incoming])
        #expect(tabs.selected?.id == pin.id && tabs.selected?.state == .open)
        #expect(tabs.selected?.address == birds && tabs.selected?.savedAddress == garden)
        try tabs.applyPins(managed: [pin.id], incoming: [pin])
        #expect(tabs.selected?.savedAddress == birds && tabs.selected?.pinHome == nil)
    }

    @Test func `An address from another Mac must be secure, or nothing changes`() async throws {
        let birds = try #require(Tab.pinDestination("birds.example"))
        let pin = Tab(address: birds, pinned: true, pinTitle: "Birds", state: .closed)
        let tabs = try await window([pin])
        defer { tabs.shutdown() }
        tabs.select(pin.id)
        let before = tabs.session
        let plain = try #require(URL(string: "http://garden.example").flatMap { WebAddress($0) })
        for incoming in [
            Tab(id: pin.id, address: plain, pinned: true, state: .closed),
            Tab(id: pin.id, pinned: true, state: .closed),
        ] {
            #expect(throws: LocalStorage.Failure.self) {
                try tabs.applyPins(managed: [pin.id], incoming: [incoming])
            }
            #expect(tabs.session == before)
        }
        let open = try #require(tabs.selected)
        #expect(!tabs.customize(open, name: "", artwork: nil, address: plain) && tabs.session == before)
    }

    @Test(arguments: [
        "", "two words", "javascript:alert(1)", "file:///etc/hosts", "https://name:word" + "@birds.example",
        "birds.example\nevil.example", "https://", "data:text/html,hi", "birds",
    ])
    func `Text that isn’t a web address never becomes a pin`(text: String) {
        #expect(Tab.pinDestination(text) == nil)
    }

    @Test func `A plain address is saved only in its secure form`() throws {
        let typed = try #require(Tab.pinDestination("http://birds.example/a"))
        #expect(typed.url.absoluteString == "https://birds.example/a" && typed.upgrade == nil)
        #expect(!typed.canReviewRouter)
    }

    @Test func `Private and ordinary tabs offer no pin editor`() async throws {
        let birds = try #require(Tab.pinDestination("birds.example"))
        let hidden = try await window([], store: nil)
        let tabs = try await window([])
        defer { hidden.shutdown(); tabs.shutdown() }
        let pin = Tab(address: birds, pinned: true, state: .closed)
        #expect(!hidden.canEdit(pin) && tabs.canEdit(pin))
        #expect(!tabs.canEdit(Tab(address: birds)) && !tabs.canEdit(Tab(pinned: true)))
        #expect(!hidden.customize(pin, name: "", artwork: nil, address: birds))
    }
}
