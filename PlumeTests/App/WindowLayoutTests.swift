import SwiftUI
import Testing
@testable import Plume

/// Exercises the live document and the native question shield without controlling the desktop.
@MainActor struct WindowLayoutTests {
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
        let panels = model.navigation.panels
        var replies = [String?]()
        let start = ContinuousClock.now
        panels.ask(site: "shore.example", kind: .confirm, message: "Continue?") { replies.append($0) }
        host.layoutSubtreeIfNeeded()
        #expect(!hitsPage())
        Attachment.record(String(describing: start.duration(to: .now)), named: "First shield layout")
        try #require(document.isDescendant(of: host))
        #expect(document.frame.height > 0 && document.frame.height < host.bounds.height)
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
        #expect(document.frame.size == host.bounds.size)
        #expect(replies == [nil])
    }
}
