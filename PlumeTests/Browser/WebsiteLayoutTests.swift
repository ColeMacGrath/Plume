import SwiftUI
import Testing
@testable import Plume

/// Renders the narrow browser content width with real, long ASCII hostnames.
@MainActor struct WebsiteLayoutTests {
    // A focusable question needs a window to install its SwiftUI focus bindings.
    private func snapshot(_ content: some View) throws -> NSImage {
        let window = NSWindow()
        let host = NSHostingView(rootView: content.fixedSize(horizontal: false, vertical: true))
        window.contentView = host
        defer { window.contentView = nil }
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        try #require(host.bounds.width == 480)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let image = NSImage(size: host.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    @Test func `Long website names fit the minimum window width`() throws {
        let page = FakePage.website(long: true).navigation
        let site = try #require(page.secureSite)
        let destination = String(repeating: "subdomain.", count: 18) + "notes.example"
        page.panels.offer(from: site, url: URL(string: "https://" + destination))
        try #require(page.panels.popup != nil)
        let content = PagePanel(page: page) { _ in }
            .frame(width: 480)
            .background(Color(nsColor: .windowBackgroundColor))
        let popup = try snapshot(content)
        Attachment.record(popup, named: "Long destination")
        #expect(popup.size.height > 60 && popup.size.height < 180)
        page.panels.ask(site: site, kind: .alert, message: "Question") { _ in }
        let alert = try snapshot(content)
        Attachment.record(alert, named: "Long website")
        #expect(alert.size.height > 60 && alert.size.height < 200)
    }
}
