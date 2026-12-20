import AppKit
import Testing
@testable import Plume

/// Verifies that the overlay cannot appear after cancellation or replace verified site information.
@MainActor struct SidebarPresentationTests {
    /// Once the grid covers a document, movement and release still belong to its original pinch.
    @Test(arguments: ["release", "cancel", "resign"])
    func pinchThroughCover(ending: String) throws {
        let host = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless,
            backing: .buffered, defer: false)
        let view = ChromiumView()
        let page = PageNavigation()
        let overview = TabOverview()
        let pinch = PagePinchSession()
        host.contentView?.addSubview(view)
        defer {
            pinch.cancel()
            view.removeFromSuperview()
        }
        view.gestureOwner = page
        page.onOverview = { value, ended in overview.pinch(value, ended: ended) }
        #expect(pinch.update(-0.04, phase: .began, in: view, scale: 1) == nil)
        try #require(overview.isTracking)
        view.shielded = true
        #expect(pinch.update(-0.25, phase: .changed, in: view, scale: 1) == nil)
        #expect((overview.tracking ?? 0) > 0.5)
        if ending == "resign" {
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: host)
        } else {
            let phase: NSEvent.Phase = ending == "release" ? .ended : .cancelled
            #expect(pinch.update(0, phase: phase, in: view, scale: 1) == nil)
        }
        #expect(!overview.isTracking)
        #expect(overview.expanding == (ending == "release"))
        overview.reset()
        #expect(pinch.update(-0.4, phase: .changed, in: view, scale: 1) == nil)
        #expect(pinch.update(-0.4, phase: .began, in: view, scale: 1) == nil)
        #expect(overview.token == nil)
    }

    @Test func `A pinch starting zoomed in cannot switch routes at one times`() {
        var route = PagePinch()
        #expect(route.change(-0.4, phase: .began, scale: 1.3, allowed: true) == .zoom(1))
        #expect(route.change(-0.3, phase: .changed, scale: 1, allowed: true) == .zoom(1))
        #expect(route.change(0, phase: .ended, scale: 1, allowed: true) == .none)
        #expect(route.change(-0.35, phase: .began, scale: 1, allowed: true) == .overview(1, false))
        #expect(route.change(0, phase: .cancelled, scale: 1, allowed: true) == .overview(0, true))
        #expect(route.change(-0.1, phase: .changed, scale: 1, allowed: true) == .none)
    }

    @Test func `A pinch follows accumulated motion even after crossing the end of the grid`() {
        var route = PagePinch()
        #expect(route.change(-0.35, phase: .began, scale: 1, allowed: true) == .overview(1, false))
        #expect(route.change(-0.35, phase: .changed, scale: 1, allowed: true) == .overview(1, false))
        #expect(route.change(0.35, phase: .changed, scale: 1, allowed: true) == .overview(1, false))
        #expect(route.change(0.175, phase: .changed, scale: 1, allowed: true) == .overview(0.5, false))
        #expect(route.change(0.175, phase: .ended, scale: 1, allowed: true) == .overview(0, true))
    }

    @Test func `The overview cards move with the gesture and reach their exact grid frames`() {
        let size = CGSize(width: 760, height: 550)
        let layout = OverviewLayout(size: size)
        let active = layout.frame(at: 1, anchor: 1, progress: 0)
        #expect(active == CGRect(origin: .zero, size: size))
        for index in 0..<layout.capacity {
            let start = layout.frame(at: index, anchor: 1, progress: 0)
            let end = layout.frame(at: index, anchor: 1, progress: 1)
            let middle = layout.frame(at: index, anchor: 1, progress: 0.5)
            #expect(end == layout.frame(at: index))
            #expect(middle != start && middle != end)
        }
    }

    @Test(arguments: [0.1, 0.5, 1.0])
    func `A short pinch returns to the same document`(value: Double) {
        let grid = TabOverview()
        grid.pinch(value, ended: false)
        #expect(grid.token != nil && grid.tracking == value && grid.isTracking)
        grid.pinch(value, ended: true)
        #expect(grid.expanding == (value >= 0.5))
        #expect(!grid.isTracking)
        grid.reset()
        #expect(grid.tracking == nil && grid.token == nil && grid.destination == nil)
    }

    @Test(arguments: [
        CGSize(width: 760, height: 480), CGSize(width: 512, height: 448), CGSize(width: 1072, height: 816),
    ])
    func `The visible grid stays bounded as the tab count grows`(size: CGSize) {
        let layout = OverviewLayout(size: size)
        #expect(layout.capacity <= 9)
        let viewport = CGRect(origin: .zero, size: size)
        for index in [0, 1, 99, 999] {
            #expect(viewport.contains(layout.frame(at: index)))
            #expect(layout.frame(at: index) == layout.frame(at: index + layout.capacity))
        }
    }

    @Test func `A card choice survives a second dismissal during its return`() {
        let grid = TabOverview()
        let id = UUID()
        grid.toggle()
        grid.choose(id)
        grid.choose(nil)
        grid.choose(UUID())
        #expect(grid.destination == id)
        #expect(!grid.expanding)
        grid.reset()
        grid.choose(id)
        #expect(grid.destination == nil)
    }

    @Test func `The document cannot consume the overview shortcut`() {
        #expect(BrowserKeys.reserved("\\", [.command, .shift]))
        #expect(!BrowserKeys.reserved("\\", []))
    }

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
