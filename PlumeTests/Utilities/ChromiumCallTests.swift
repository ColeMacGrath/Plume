import AppKit
import Testing
import XPC
@testable import Plume

/// Runs call pages in the real engine with fixed in-memory documents and no network or hardware.
@MainActor @Suite(.serialized) struct ChromiumCallTests {
    /// One mounted offline page, whose engine is released on close.
    private final class Fixture {
        let engine: ChromiumPage
        let window: NSWindow
        private let policy = ScriptPolicy.preview(available: true, failure: nil)

        init(_ path: String) throws {
            let address = try #require(AddressInput.destination("https://plume-call.invalid/" + path))
            engine = ChromiumPage(
                storage: WebKitStorage(), space: nil, restoration: PageRestoration(address: address, engine: .chromium))
            engine.status.scripts = policy
            let rect = NSRect(x: 0, y: 0, width: 640, height: 480)
            window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSView(frame: rect)
            window.contentView = host
            let view = engine.open { _ in }
            view.frame = rect
            host.addSubview(view)
            view.layoutSubtreeIfNeeded()
        }

        var title: String? { engine.status.decoration.title }

        func wait(for prefix: String) async throws {
            for _ in 0..<300 where title?.hasPrefix(prefix) != true && engine.status.failure == nil {
                try await Task.sleep(for: .milliseconds(40))
            }
            try #require(title?.hasPrefix(prefix) == true, "The page reported \(title ?? "nothing")")
        }

        /// Gives the page the trusted click Chromium requires.
        func click() throws {
            let view = try #require(window.contentView?.subviews.first as? ChromiumView)
            for kind in ["down", "up"] {
                view.send(ChromiumMessage.mouse) {
                    $0["kind"] = kind
                    $0["x"] = 40.0
                    $0["y"] = 40.0
                    $0["button"] = Int64(0)
                    $0["clicks"] = Int64(1)
                    $0["modifiers"] = Int64(0)
                }
            }
        }

        func close() {
            engine.close()
            window.contentView = nil
        }
    }

    /// At background priority Chromium's audio misses its deadlines, which sounds like bumps in a call.
    @Test func openPageKeepsEngineResponsive() async throws {
        let page = try Fixture("priority")
        defer { page.close() }
        try await page.wait(for: "Priority")
        let priority = try #require(page.title.flatMap { Int($0.dropFirst("Priority ".count)) })
        // macOS runs background work at 4. Ordinary apps start at 31.
        #expect(priority >= 31)
    }

    /// The engine's own events must renew the document for a visit, whatever order Chromium reports them in.
    @Test func navigationRenewsDocument() async throws {
        let page = try Fixture("offer")
        defer { page.close() }
        for _ in 0..<300 where page.title == nil { try await Task.sleep(for: .milliseconds(40)) }
        let document = page.engine.status.searchIdentity
        page.engine.perform(.visit(try #require(AddressInput.destination("https://plume-call.invalid/priority"))))
        try await page.wait(for: "Priority")
        #expect(page.engine.status.searchIdentity != document)
    }

    /// A covered window stops drawing, even after switching tabs underneath it.
    @Test func coveredWindowStopsDrawing() async throws {
        let page = try Fixture("visibility")
        defer { page.close() }
        try await page.wait(for: "visible")
        let view = try #require(page.window.contentView?.subviews.first as? ChromiumView)
        view.cover(true)
        try await page.wait(for: "hidden")
        view.isHidden = true
        view.isHidden = false
        try await Task.sleep(for: .milliseconds(300))
        #expect(page.title == "hidden")
        view.cover(false)
        try await page.wait(for: "visible")
    }

    /// A website can't take over the display without a click or while its window isn't active.
    @Test func fullScreenNeedsActiveWindow() async throws {
        let page = try Fixture("fullscreen")
        defer { page.close() }
        page.engine.status.makeFullScreenNotice = { _, _, _ in NSView() }
        try await page.wait(for: "Refused")
        try page.click()
        try await page.wait(for: "Returned")
        #expect(page.engine.status.exitWebsite == nil)
        #expect(page.window.contentView?.subviews.first is ChromiumView)
    }

    /// Nobody can answer in an inactive window, so a leave warning must not trap the tab.
    @Test func inactiveWindowLeavesUnsentPage() async throws {
        let page = try Fixture("unsent")
        defer { page.close() }
        try await page.wait(for: "Untouched")
        try page.click()
        try await page.wait(for: "Unsent")
        page.engine.perform(.visit(try #require(AddressInput.destination("https://plume-call.invalid/priority"))))
        try await page.wait(for: "Priority")
        #expect(page.engine.status.panels.question == nil)
    }

    /// One image offered by a website as its pointer.
    struct Pointer: Sendable {
        var side: Int64 = 32
        var scale = 1.0
        var x: Int64 = 0
        var y: Int64 = 0
        var missing = 0
        var accepted = false
    }

    /// A website's own pointer must be small, complete and correctly anchored.
    @Test(arguments: [
        Pointer(x: 4, y: 4, accepted: true), Pointer(side: 64, scale: 2, y: 63, accepted: true),
        Pointer(side: 256), Pointer(side: 257, scale: 4), Pointer(x: 32), Pointer(x: -1), Pointer(missing: 128),
        Pointer(scale: 0),
    ])
    func websitePointer(sample: Pointer) {
        var event = XPCDictionary()
        event["width"] = sample.side
        event["height"] = sample.side
        event["scale"] = sample.scale
        event["x"] = sample.x
        event["y"] = sample.y
        let pixels = [UInt8](repeating: 200, count: Int(sample.side * sample.side) * 4 - sample.missing)
        event.withUnsafeUnderlyingDictionary {
            unsafe xpc_dictionary_set_data($0, "pixels", pixels, pixels.count)
        }
        let pointer = ChromiumView.cursor(ChromiumEvent(ChromiumSnapshot(event)))
        #expect((pointer != nil) == sample.accepted)
        guard let pointer else { return }
        let points = Double(sample.side) / sample.scale
        #expect(pointer.image.size == NSSize(width: points, height: points))
        #expect(pointer.hotSpot == NSPoint(x: Double(sample.x) / sample.scale, y: Double(sample.y) / sample.scale))
    }

    /// Follows the engine's events for a script address change, then for a real navigation.
    @Test func addressChangeKeepsDocument() throws {
        let room = try #require(AddressInput.destination("https://calls.example/room"))
        let engine = ChromiumPage(storage: WebKitStorage(), space: nil, restoration: nil)
        let model = BrowserModel(engine: engine)
        defer { model.close() }
        _ = model.open()
        let status = engine.status
        func send(_ operation: String, _ fill: (inout XPCDictionary) -> Void = { _ in }) {
            var event = XPCDictionary()
            fill(&event)
            engine.receive(operation, ChromiumEvent(ChromiumSnapshot(event)))
        }
        func commit(_ url: String) {
            send(ChromiumMessage.state) {
                $0["url"] = url; $0["secure"] = true
            }
        }
        send("document")
        commit(room.url.absoluteString)
        send(ChromiumMessage.state) { $0["title"] = "Standup" }
        let permissions = SitePanelModel()
        permissions.attach(status)
        status.canAnswer = { true }
        send("media") {
            $0["url"] = room.url.absoluteString
            $0["devices"] = Int64(1)
            $0["id"] = Int64(3)
        }
        let question = try #require(permissions.question)
        let document = status.searchIdentity

        commit("https://calls.example/room/lobby")
        #expect(status.searchIdentity == document)
        #expect(status.decoration.title == "Standup")
        #expect(permissions.question == question)

        // A page restored from history can commit without announcing a navigation first.
        send("document")
        commit("https://calls.example/")
        #expect(status.searchIdentity != document)
        #expect(status.decoration.title == nil)
        #expect(permissions.question == nil)

        let restored = status.searchIdentity
        send("mainNavigation")
        send("document")
        commit("https://calls.example/other")
        #expect(status.searchIdentity != restored)
    }
}
