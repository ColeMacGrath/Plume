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

    /// Adds up the real widths, from the trailing edge to the sidebar button that sits above the row.
    @Test(arguments: 0...3, [false, true])
    func `Back and Forward stay clear of the sidebar button`(icons: Int, narrow: Bool) {
        func width(_ symbols: [String], spacing: CGFloat = Theme.space, scale: Image.Scale = .medium) -> CGFloat {
            let row = HStack(spacing: spacing) {
                ForEach(symbols, id: \.self) { symbol in Button("Button", systemImage: symbol) {} }
            }
            return NSHostingView(rootView: row.imageScale(scale).labelStyle(.iconOnly).buttonStyle(.borderless))
                .fittingSize.width
        }
        var used = width(["arrow.backward", "arrow.forward"])
        // The puzzle piece gives way to three permission icons, or to any in a narrow sidebar.
        if icons < (narrow ? 1 : 3) { used += Theme.space + width(["puzzlepiece.extension"]) }
        #if !PLUME_STORE
            used += CGFloat(narrow ? 0 : ChromeButtons.room(beside: icons)) * (Theme.space + Theme.icon)
        #endif
        if icons > 0 {
            let symbols = ["location.fill", "video.fill", "mic.fill"].prefix(narrow ? 1 : icons)
            used +=
                Theme.space + width(Array(symbols), spacing: Theme.compact, scale: symbols.count > 1 ? .small : .medium)
        }
        let start = Theme.trafficLights + width(["sidebar.left"])
        #expect(
            start + Theme.compact + used <= (narrow ? Theme.sidebarRange.lowerBound : Theme.sidebar) - Theme.inset
                - Theme.gap)
    }
}
