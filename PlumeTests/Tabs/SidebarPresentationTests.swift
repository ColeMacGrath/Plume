import Testing
import WebKit
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Verifies that the overlay cannot appear after cancellation or replace verified site information.
@MainActor struct SidebarPresentationTests {
    @Test func `Control focus cannot pin or reopen a panel revealed by the pointer`() {
        var sidebar = SidebarPresentation(fixed: false)
        sidebar.edge(true)
        sidebar.reveal()
        sidebar.controlFocus(true)
        #expect(sidebar.floating && !sidebar.focused)
        sidebar.panel(false)
        #expect(!sidebar.visible)
        sidebar.controlFocus(true)
        #expect(!sidebar.visible)

        sidebar.focus(true)
        sidebar.controlFocus(true)
        sidebar.panel(false)
        #expect(sidebar.floating && sidebar.focused)
        sidebar.controlFocus(false)
        #expect(!sidebar.visible)
    }

    @Test func `A popover keeps its anchor when the list loses focus and releases it on dismissal`() {
        var sidebar = SidebarPresentation(fixed: false)
        sidebar.edge(true)
        sidebar.reveal()
        sidebar.controlFocus(true)
        sidebar.showPopover(true)
        sidebar.controlFocus(false)
        sidebar.panel(false)
        #expect(sidebar.floating && !sidebar.focused)
        sidebar.showPopover(false)
        #expect(!sidebar.visible)
        sidebar.showPopover(true)
        #expect(sidebar.floating)
        sidebar.reset()
        #expect(!sidebar.visible && !sidebar.popoverOpen)
    }

    /// Downloads keeps its own hold across pointer, keyboard and tab card transitions.
    @Test func downloadsHold() {
        var sidebar = SidebarPresentation(fixed: false)
        sidebar.edge(true)
        sidebar.reveal()
        sidebar.showDownloads(true)
        sidebar.hold(true)
        sidebar.panel(false)
        sidebar.focus(false)
        sidebar.hold(false)
        #expect(sidebar.floating)
        sidebar.showDownloads(false)
        #expect(!sidebar.visible)

        sidebar.choose(.rail)
        sidebar.peek()
        sidebar.showDownloads(true)
        sidebar.focus(true)
        sidebar.panel(false)
        sidebar.showDownloads(false)
        #expect(sidebar.floating)
        sidebar.focus(false)
        #expect(sidebar.visible && !sidebar.expanded)
        sidebar.peek()
        sidebar.showDownloads(true)
        sidebar.reset()
        #expect(!sidebar.downloadsOpen && !sidebar.floating)
        sidebar.choose(.full)
        sidebar.showDownloads(true)
        #expect(sidebar.expanded && !sidebar.downloadsOpen)
    }

    /// Once the grid covers a document, movement and release still belong to its original pinch.
    @Test(arguments: ["release", "cancel", "resign"])
    func pinchThroughCover(ending: String) throws {
        let host = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless,
            backing: .buffered, defer: false)
        #if !PLUME_STORE
            let view = ChromiumView()
        #else
            let view = try #require(
                WebKitStorage().makeView(configuration: WKWebViewConfiguration()) as? any ShieldedPage)
        #endif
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

    @Test func `A tab card keeps the floating panel open only while it is on screen`() {
        var state = SidebarPresentation()
        state.hold(true)
        #expect(!state.held && state.fixed)
        state.choose(.hidden)
        state.edge(true)
        state.reveal()
        state.hold(true)
        state.panel(false)
        #expect(state.held && state.floating)
        state.hold(false)
        #expect(!state.held && !state.visible)
        // Coming back to the panel first leaves it open.
        state.edge(true)
        state.reveal()
        state.hold(true)
        state.panel(false)
        state.panel(true)
        state.hold(false)
        #expect(state.floating)
        // Choosing a size drops an earlier card.
        state.hold(true)
        state.toggle()
        #expect(!state.held && !state.floating)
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

    /// A sidebar hidden from the rail comes back as the rail, whatever the panel over the page looked like.
    @Test(arguments: [SidebarSize.full, .rail])
    func `The sidebar button brings back the last size from the floating panel`(size: SidebarSize) {
        var state = SidebarPresentation()
        state.choose(size)
        state.toggle()
        #expect(state.size == .hidden && state.last == size)
        state.edge(true)
        state.reveal()
        #expect(state.floating && state.expanded)
        state.toggle()
        #expect(state.shown == size && !state.floating)
        // The shortcut takes the same path without a panel.
        state.toggle()
        state.toggle()
        #expect(state.shown == size)
    }

    @Test func `A panel over the rail closes back to the rail`() {
        var state = SidebarPresentation()
        state.choose(.rail)
        state.peek()
        #expect(state.floating && state.expanded && state.shown == .rail)
        state.toggle()
        #expect(state.shown == .rail && !state.floating && !state.expanded)
        state.focus(true)
        #expect(state.floating)
        state.focus(false)
        #expect(!state.floating)
        state.peek()
        state.panel(false)
        #expect(!state.floating && state.shown == .rail)
        state.flip(SidebarWidth())
        state.peek()
        #expect(state.shown == .full && !state.floating)
    }

    @Test func `A small window borrows the rail and gives the full sidebar back`() {
        let width = SidebarWidth()
        width.set(340)
        var state = SidebarPresentation()
        width.fit(260)
        state.crowd(width.crowded)
        #expect(state.shown == .rail && state.size == .full && state.fixed)
        width.fit(360)
        state.crowd(width.crowded)
        #expect(state.shown == .full && width.resting == 340)
        // Asking for the full sidebar in a small window makes it fit.
        width.fit(260)
        state.crowd(width.crowded)
        state.flip(width)
        #expect(state.shown == .full && width.resting == 260)
    }

    @Test func `Dragging changes the size once per limit and never moves a floating panel`() {
        var state = SidebarPresentation()
        let early = state.drag(to: 200)
        #expect(!early)
        let first = state.drag(to: 120)
        let second = state.drag(to: 120)
        #expect(first && !second && state.shown == .rail && state.last == .rail)
        let hid = state.drag(to: 0)
        #expect(hid && state.shown == .hidden && state.last == .rail)
        state.edge(true)
        state.reveal()
        let moved = state.drag(to: 300)
        #expect(!moved)
        #expect(state.floating && state.size == .hidden)
    }

    @Test func `Arrow keys stop at the narrowest width before the next size`() {
        let width = SidebarWidth()
        var state = SidebarPresentation()
        for _ in 0..<3 { state.nudge(-Theme.widthStep, width: width) }
        #expect(state.shown == .full && width.resting == 208)
        state.nudge(-Theme.widthStep, width: width)
        #expect(state.shown == .rail)
        state.nudge(-Theme.widthStep, width: width)
        #expect(state.shown == .hidden)
        state.nudge(Theme.widthStep, width: width)
        #expect(state.shown == .full && width.resting == 208)
        for _ in 0..<30 { state.nudge(Theme.widthStep, width: width) }
        #expect(width.resting == Theme.sidebarRange.upperBound)
    }

    @Test func `A restored window starts without a panel`() {
        var state = SidebarPresentation()
        state.choose(.rail)
        state.peek()
        state.restore(SidebarChoice(size: .hidden, last: .rail, width: 300))
        #expect(!state.visible && !state.inside)
        state.toggle()
        #expect(state.shown == .rail)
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
