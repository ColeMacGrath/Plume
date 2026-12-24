import SwiftUI
import Testing
@testable import Plume

/// Exercises the live document and the native question shield without controlling the desktop.
@MainActor struct WindowLayoutTests {
    @Test func `Only Reload stays available while inspecting the current site`() {
        let browser = FakePage.website()
        let tabs = TabsModel(store: nil) { _ in browser }
        defer { browser.close() }
        func commands(suspended: Bool) -> SidebarActions {
            SidebarActions(
                suspended: suspended, fixed: true, tabs: tabs, browser: browser, toggle: {}, edit: {}, browse: {})
        }
        let actions = commands(suspended: false)
        #expect(!actions.blocked)
        browser.navigation.scripts = ScriptPolicy()
        browser.navigation.showingScripts = true
        #expect(actions.blocked)
        #expect(actions.reloadTarget === browser)
        #expect(commands(suspended: true).reloadTarget == nil)
        browser.navigation.location = .empty
        #expect(actions.reloadTarget == nil)
    }

    @Test func `Reattaching the header keeps three distinct system controls`() throws {
        let window = NSWindow()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: Theme.trafficLights, height: Theme.header))
        window.contentView = host
        let row = SidebarWindowButtons.Row(frame: host.bounds)
        host.addSubview(row)
        host.layoutSubtreeIfNeeded()
        let original = row.subviews
        try #require(original.count == 3)
        for _ in 0..<5 {
            row.removeFromSuperview()
            host.addSubview(row)
            host.layoutSubtreeIfNeeded()
            #expect(row.subviews.map(ObjectIdentifier.init) == original.map(ObjectIdentifier.init))
            #expect(original[0].frame.maxX < original[1].frame.minX)
            #expect(original[1].frame.maxX < original[2].frame.minX)
            for button in original {
                #expect(abs(button.frame.midY - row.bounds.midY) < 1)
            }
        }
    }

    @Test(arguments: [false, true])
    func liveResize(ordinaryPolicy: Bool) async throws {
        let address = try #require(AddressInput.destination("shore.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: UITestOptions.shore)
        let model = BrowserModel(engine: engine)
        if ordinaryPolicy { model.navigation.scripts = ScriptPolicy() }
        let window = NSWindow()
        func view(_ width: CGFloat) -> some View {
            BrowserView(model: model) { EmptyView() }
                .modifier(SidebarViewport(width: width))
        }
        let host = NSHostingView(rootView: view(0))
        window.contentView = host
        defer {
            window.contentView = nil
            model.close()
        }
        window.setContentSize(Theme.window)
        host.layoutSubtreeIfNeeded()
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        host.layoutSubtreeIfNeeded()
        let document = model.open()
        let location = model.navigation.location
        #expect(model.navigation.runningScripts == ordinaryPolicy)
        model.draft = "draft"
        let full = Theme.sidebar
        for width in [0, full / 4, full / 2, full, full / 2, full / 4, 0] {
            host.rootView = view(width)
            host.layoutSubtreeIfNeeded()
            try #require(document.isDescendant(of: host))
            let surface = try #require(document as? any ShieldedPage)
            let bounds = document.convert(document.bounds, to: host)
            #expect(bounds.minX == 0)
            #expect(bounds.width == host.bounds.width)
            var frame = bounds
            frame.origin.x += surface.leadingInset
            frame.size.width -= surface.leadingInset
            #expect(abs(frame.minX - width) < 1)
            #expect(abs(frame.midX - host.bounds.midX - width / 2) < 1)
            #expect(abs(frame.maxX - host.bounds.maxX) < 1)
            #expect(abs(frame.width - (host.bounds.width - width)) < 1)
            #expect(model.picture == nil)
            #expect(model.navigation.location == location)
            #expect(model.draft == "draft")
            if width > 0 {
                let behind = host.hitTest(CGPoint(x: width / 2, y: frame.midY))
                #expect(behind?.isDescendant(of: document) != true)
            }
            let hit = try #require(host.hitTest(CGPoint(x: frame.midX, y: frame.midY)))
            #expect(hit.isDescendant(of: document))
        }
    }

    @Test func `Reversing a fixed toggle only changes the current target`() {
        var state = SidebarPresentation()
        state.toggle()
        state.toggle()
        state.toggle()
        #expect(!state.fixed)
        #expect(!state.visible)
        state.toggle()
        #expect(state.fixed)
    }

    /// Full screen lends the document to another window.
    ///
    /// A question asked meanwhile must still cover it.
    @Test func `A question covers a page that is away in full screen`() async throws {
        let address = try #require(AddressInput.destination("shore.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: UITestOptions.shore)
        let model = BrowserModel(engine: engine)
        let window = NSWindow()
        let host = NSHostingView(rootView: BrowserView(model: model, openChild: { _ in }) { EmptyView() })
        window.contentView = host
        defer {
            window.contentView = nil
            model.close()
        }
        window.setContentSize(Theme.window)
        host.layoutSubtreeIfNeeded()
        func settles(_ done: () -> Bool) async throws {
            let limit = ContinuousClock.now + .seconds(10)
            while !done(), .now < limit { try await Task.sleep(for: .milliseconds(10)) }
            try #require(done())
        }
        try await settles { model.phase == .ready }
        let document = model.open()
        let page = try #require(document as? any ShieldedPage)
        let home = try #require(unsafe document.superview)
        let away = NSView(frame: home.bounds)
        away.addSubview(document)
        model.navigation.panels.ask(site: "shore.example", kind: .leave, message: "") { _ in }
        try await settles { page.shielded }
        home.addSubview(document)
        #expect(page.shielded && !document.acceptsFirstResponder)
        let question = try #require(model.navigation.panels.question)
        model.navigation.panels.finish(question, value: nil)
        try await settles { !page.shielded }
        #expect(!document.isHidden)
    }

    @Test func `Resizing keeps the document mounted and questions intercept page clicks`() async throws {
        let address = try #require(AddressInput.destination("shore.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: UITestOptions.shore)
        let model = BrowserModel(engine: engine)
        let window = NSWindow()
        let host = NSHostingView(rootView: BrowserView(model: model, openChild: { _ in }) { EmptyView() })
        window.contentView = host
        defer {
            window.contentView = nil
            model.close()
        }
        window.setContentSize(Theme.window)
        host.layoutSubtreeIfNeeded()
        let deadline = ContinuousClock.now + .seconds(10)
        while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.phase == .ready)
        let document = model.open()
        var samples = [Duration]()
        for index in 1...60 {
            let size = CGSize(width: 1040 - index * 6, height: 810 - index * 4)
            let start = ContinuousClock.now
            window.setContentSize(size)
            host.layoutSubtreeIfNeeded()
            samples.append(start.duration(to: .now))
            try #require(document.isDescendant(of: host))
            #expect(document.frame.size == host.bounds.size)
            await Task.yield()
        }
        samples.sort()
        Attachment.record("Median \(samples[30]), p95 \(samples[56])", named: "Native layout, 60 resizes")

        func hitsPage() -> Bool {
            let point = CGPoint(x: host.frame.midX, y: host.frame.midY)
            return host.hitTest(point)?.isDescendant(of: document) == true
        }

        try #require(hitsPage())
        let original = document.frame
        let accessible = document.isAccessibilityElement()
        let panels = model.navigation.panels
        var replies = [String?]()
        let start = ContinuousClock.now
        panels.ask(site: "shore.example", kind: .confirm, message: "Continue?") { replies.append($0) }
        host.layoutSubtreeIfNeeded()
        #expect(!hitsPage())
        Attachment.record(String(describing: start.duration(to: .now)), named: "First shield layout")
        try #require(document.isDescendant(of: host))
        #expect(document.frame.height > 0)
        #expect(document.frame == original)
        #expect(document.frame.size == host.bounds.size)
        #expect(!document.isAccessibilityElement())
        #expect(document.accessibilityChildren()?.isEmpty == true)
        #expect(document.accessibilityChildrenInNavigationOrder()?.isEmpty == true)
        #expect(document.accessibilityVisibleChildren()?.isEmpty == true)
        for x in [Theme.margin, host.bounds.maxX - Theme.margin] {
            for y in [Theme.margin, host.bounds.maxY - Theme.margin] {
                let hit = try #require(host.hitTest(CGPoint(x: x, y: y)))
                #expect(!hit.isDescendant(of: document))
            }
        }
        try #require(replies.isEmpty)
        let item = try #require(panels.question)
        let settled = ContinuousClock.now + .seconds(Theme.fade)
        while .now < settled {
            #expect(!hitsPage())
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(replies.isEmpty)
        panels.finish(item, value: nil)
        host.layoutSubtreeIfNeeded()
        #expect(!hitsPage())
        let release = ContinuousClock.now + .seconds(3)
        while !hitsPage() && .now < release {
            try await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
        }
        #expect(hitsPage())
        #expect(document.isAccessibilityElement() == accessible)
        #expect(document.frame.size == host.bounds.size)
        #expect(replies == [nil])
    }
}
