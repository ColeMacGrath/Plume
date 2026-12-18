import Foundation
import Testing
@testable import Plume

/// Verifies that the overlay cannot appear after cancellation or replace verified site information.
@MainActor struct SidebarPresentationTests {
    @Test func `A pass across the edge or a switch to another window cancels the reveal`() {
        var state = SidebarPresentation()
        state.edge(true)
        #expect(!state.waiting && state.fixed)
        state.toggle()
        state.panel(true)
        state.edge(true)
        #expect(state.waiting && !state.visible)
        state.edge(false)
        state.reveal()
        #expect(!state.visible)
        state.edge(true)
        state.reset()
        state.reveal()
        #expect(!state.visible)
        state.panel(true)
        state.edge(true)
        state.reveal()
        state.edge(false)
        #expect(state.visible && !state.fixed)
        state.panel(false)
        #expect(!state.visible)
    }

    @Test func `Moving straight from Hide Sidebar to the edge reveals the panel`() {
        var state = SidebarPresentation()
        state.toggle()
        // The pointer stays inside the panel bounds throughout, so only the narrow edge reports entry.
        state.edge(true)
        state.reveal()
        #expect(state.floating && state.inside)
        state.edge(false)
        #expect(state.visible)
        state.panel(false)
        #expect(!state.visible)
    }

    @Test func `A hover reveal never reserves space or changes the fixed preference`() {
        var state = SidebarPresentation()
        state.toggle()
        state.edge(true)
        state.reveal()
        #expect(state.visible && !state.fixed)
        state.toggle()
        #expect(state.fixed && !state.floating)
        state.panel(false)
        #expect(state.fixed && state.visible)
        state.toggle()
        state.reveal()
        #expect(!state.visible)
    }

    @Test func `Typing holds the sidebar open and pinning cancels the timer`() {
        var state = SidebarPresentation()
        state.toggle()
        state.focus(true)
        state.panel(false)
        #expect(state.visible && !state.fixed)
        state.focus(false)
        #expect(!state.visible)
        state.panel(true)
        state.edge(true)
        state.toggle()
        state.reveal()
        #expect(state.fixed && !state.floating && !state.waiting)
        state.toggle()
        #expect(!state.visible)
    }

    @Test func `A site cannot conceal a change of authority scheme or trust behind a familiar path`() throws {
        func origin(_ text: String, trusted: Bool = true) throws -> SidebarOrigin {
            let url = try #require(URL(string: text))
            let address = try #require(WebAddress(url))
            return try #require(SidebarOrigin(.web(address, secure: trusted)))
        }
        let site = try origin("https://birds.example/notes")
        let path = try origin("https://birds.example/other?name=lake.example")
        #expect(site == path)
        for address in [
            "https://birds.example.invalid/notes", "https://birds.example:8443/notes", "http://birds.example/notes",
        ] {
            let other = try origin(address)
            #expect(site != other)
        }
        let downgraded = try origin("https://birds.example/notes", trusted: false)
        #expect(site != downgraded)
        #expect(SidebarOrigin(.empty) == nil)
        #expect(SidebarOrigin(.local) == nil)
    }
}
