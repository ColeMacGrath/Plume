import SwiftUI
import Testing
@testable import Plume

/// Renders the narrow browser content width with real, long ASCII hostnames.
@MainActor struct WebsiteLayoutTests {
    @Test func `Long website names fit the minimum window width`() throws {
        let page = FakePage.website(long: true).navigation
        let site = try #require(page.secureSite)
        let destination = String(repeating: "subdomain.", count: 18) + "notes.example"
        page.panels.offer(from: site, url: URL(string: "https://" + destination))
        try #require(page.panels.popup != nil)
        let content = PagePanel(page: page) { _ in }
            .frame(width: 480)
            .background(Color(nsColor: .windowBackgroundColor))
        let popup = try #require(ImageRenderer(content: content).nsImage)
        Attachment.record(popup, named: "Long destination")
        #expect(popup.size.height > 60 && popup.size.height < 180)
        page.panels.ask(site: site, kind: .alert, message: "Question") { _ in }
        let alert = try #require(ImageRenderer(content: content).nsImage)
        Attachment.record(alert, named: "Long website")
        #expect(alert.size.height > 60 && alert.size.height < 200)
    }
}
