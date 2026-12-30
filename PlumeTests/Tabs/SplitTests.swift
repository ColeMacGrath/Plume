import CoreGraphics
import Foundation
import Testing
@testable import Plume

/// Puts pinned sites and tabs beside each other with made-up pages.
@MainActor struct SplitTests {
    private let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }

    /// Opens each site in its own tab, as if its page had arrived.
    private func open(_ sites: String...) async throws -> [UUID] {
        await tabs.restore(UUID())
        for site in sites {
            let address = try #require(AddressInput.destination(site))
            try #require(
                tabs.selected?.address == nil
                    ? tabs.visitFromStart(address) : tabs.openTab(address, selecting: true) != nil)
            tabs.current?.navigation.location = .web(address, secure: true)
        }
        return tabs.session.tabs.map(\.id)
    }

    private func tab(_ id: UUID) throws -> Tab { try #require(tabs.session.tabs.first { $0.id == id }) }

    // MARK: The same pinned site twice

    /// The pin stands on another page of its site.
    ///
    /// Its second page is the saved one.
    @Test func `Choosing the pin of a waiting split opens its saved address beside it`() async throws {
        let pin = try #require(try await open("birds.example/home").first)
        tabs.togglePin(pin)
        tabs.current?.navigation.location = .web(
            try #require(AddressInput.destination("birds.example/deep")), secure: true)
        #expect(!tabs.canRepeat(pin))
        tabs.choose(pin)
        #expect(tabs.session.tabs.count == 1)
        tabs.beginSplit()
        try #require(tabs.reservedLeft == true && tabs.canRepeat(pin))
        tabs.choose(pin)
        let pair = try #require(tabs.pair)
        let copy = try tab(try #require(pair.other(pin)))
        #expect(!copy.pinned && copy.address?.url.path() == "/home")
        #expect(try tab(pin).pinned && tab(pin).address?.url.path() == "/deep")
        // Both halves are full now, so the pin only comes to the front.
        tabs.choose(pin)
        #expect(tabs.session.tabs.count == 2 && tabs.session.selection == pin)
        #expect(tabs.session.tabs.count(where: \.pinned) == 1)
    }

    @Test func `An ordinary tab never opens twice`() async throws {
        let id = try #require(try await open("birds.example").first)
        tabs.beginSplit()
        #expect(!tabs.canRepeat(id) && tabs.repeatPin(id) == nil)
        tabs.choose(id)
        #expect(tabs.session.tabs.count == 1 && tabs.pair == nil)
    }

    @Test func `A full window repeats nothing and keeps no empty tab`() async throws {
        let pin = try #require(try await open("birds.example").first)
        tabs.togglePin(pin)
        tabs.beginSplit()
        let address = try #require(AddressInput.destination("nests.example"))
        while tabs.session.tabs.count < 1000 { _ = try #require(tabs.openTab(address, selecting: false)) }
        #expect(!tabs.canRepeat(pin))
        tabs.choose(pin)
        #expect(tabs.session.tabs.count == 1000 && tabs.pair == nil)
    }

    // MARK: Pairing

    @Test func `Only a free tab joins another one`() async throws {
        let ids = try await open("birds.example", "nests.example", "eggs.example")
        #expect(!tabs.canPair(ids[0], with: ids[0]) && !tabs.canPair(UUID()))
        #expect(tabs.canPair(ids[0], with: ids[1]) && tabs.canPair(ids[0]))
        try #require(tabs.join(ids[0], to: ids[1], onLeft: true))
        #expect(tabs.leftSide(of: ids[0]) == true && tabs.leftSide(of: ids[1]) == false)
        #expect(!tabs.canPair(ids[2], with: ids[0]) && !tabs.canPair(ids[0], with: ids[2]))
        #expect(!tabs.join(ids[2], to: ids[1]))
        tabs.ungroup(ids[1])
        #expect(tabs.groups.isEmpty && tabs.session.tabs.count == 3)
        #expect(tabs.canPair(ids[2], with: ids[0]))
    }

    @Test func `Closing many tabs keeps the selected one and saves once`() async throws {
        let store = FakeTabStore()
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        await tabs.restore(UUID())
        let address = try #require(AddressInput.destination("birds.example"))
        for _ in 0..<20 { _ = try #require(tabs.openTab(address, selecting: true)) }
        let kept = try #require(tabs.session.selection)
        await tabs.flush()
        let before = await store.saves
        tabs.closeAll(tabs.session.tabs.map(\.id))
        #expect(tabs.session.tabs.map(\.id) == [kept] && tabs.session.selection == kept)
        await tabs.flush()
        #expect(await store.saves == before + 1)
    }

    #if os(macOS)
        // MARK: Dragging over the page

        private let frame = CGRect(x: 250, y: 0, width: 1000, height: 700)

        /// A closed pin has no page yet, and a fresh window has only its start page.
        @Test(arguments: [true, false])
        func `A closed pin dropped on the start page waits on that side`(leading: Bool) async throws {
            let ids = try await open("birds.example", "nests.example")
            for id in ids { tabs.togglePin(id) }
            for id in ids { tabs.close(id) }
            try #require(tabs.showStartPage() && tabs.acceptsPage)
            tabs.splitTarget = frame
            let point = CGPoint(x: leading ? 400 : 1100, y: 300)
            tabs.guideSplit(try tab(ids[0]), at: point)
            #expect(tabs.landing?.source == ids[0] && tabs.landing?.leading == leading)
            #expect(tabs.finishSplit(ids[0], at: point))
            #expect(tabs.reservedLeft == leading && tabs.session.selection == ids[0] && tabs.landing == nil)
            // The second one takes the free side, wherever it is let go.
            tabs.guideSplit(try tab(ids[1]), at: CGPoint(x: leading ? 1100 : 400, y: 300))
            #expect(tabs.finishSplit(ids[1], at: CGPoint(x: leading ? 1100 : 400, y: 300)))
            #expect(tabs.leftSide(of: ids[0]) == leading && tabs.leftSide(of: ids[1]) == !leading)
        }

        @Test func `The page follows its address to one side`() async throws {
            let id = try #require(try await open("birds.example").first)
            tabs.splitTarget = frame
            tabs.dragPage(to: CGPoint(x: 1100, y: 300))
            #expect(tabs.lifted?.id == id && tabs.landing?.leading == false)
            // Outside the page nothing happens.
            tabs.dragPage(to: CGPoint(x: 100, y: 300))
            #expect(tabs.landing == nil)
            #expect(!tabs.dropPage(at: nil))
            #expect(tabs.lifted == nil && !tabs.grouped)
            tabs.dragPage(to: CGPoint(x: 1100, y: 300))
            #expect(tabs.dropPage(at: CGPoint(x: 1100, y: 300)))
            #expect(tabs.reservedLeft == false)
        }

        @Test func `The start page can't be dragged`() async throws {
            _ = try await open()
            tabs.splitTarget = frame
            tabs.dragPage(to: CGPoint(x: 1100, y: 300))
            #expect(tabs.landing == nil && !tabs.dropPage(at: CGPoint(x: 1100, y: 300)) && !tabs.grouped)
        }
    #endif
}
