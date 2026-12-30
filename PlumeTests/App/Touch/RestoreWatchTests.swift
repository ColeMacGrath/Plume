import Foundation
import Testing
@testable import Plume

/// Checks when Plume asks before it opens the page from last time.
@MainActor struct RestoreWatchTests {
    /// One launch with the given storage.
    private func launch(_ defaults: UserDefaults, settles: Bool) -> Bool {
        let watch = RestoreWatch(defaults: defaults)
        let asks = watch.asks
        watch.begin()
        if settles { watch.settle() }
        return asks
    }

    @Test func `Only two early ends in a row raise the question, and the answer ends it`() throws {
        let name = "RestoreWatchTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!launch(defaults, settles: false))
        #expect(!launch(defaults, settles: true), "One early end can be anything")
        #expect(!launch(defaults, settles: false))
        #expect(!launch(defaults, settles: false))
        #expect(launch(defaults, settles: false))
        #expect(launch(defaults, settles: true), "The question stays until it is answered")
        #expect(!launch(defaults, settles: true))
        #expect(defaults.object(forKey: "unfinishedRestores") == nil)
    }

    @Test func `A window opened before the answer loads nothing`() async throws {
        let browser = TouchBrowser(WindowSessions(), restores: .example)
        defer { browser.close() }
        _ = await browser.open(nil, last: nil)
        #expect(browser.tabs.ready && browser.tab.page == nil)
        #expect(browser.tabs.session.tabs.count == 1, "The start page that is already there is enough")
    }
}
