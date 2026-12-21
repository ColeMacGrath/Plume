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
}
