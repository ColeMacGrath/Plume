import Foundation
import Testing
@testable import Plume

/// Rejects forged, excessive and stale notifications without asking the system for access.
@MainActor struct SiteNotificationsTests {
    @Test func `A signal has a fixed shape and a trusted active main frame`() {
        let site = "shore.example"
        #expect(PageSignals.allows(site, sender: site, main: true, active: true, text: "unread"))
        #expect(!PageSignals.allows(site, sender: site, main: false, active: true, text: "unread"))
        #expect(!PageSignals.allows(site, sender: site, main: true, active: false, text: "unread"))
        #expect(!PageSignals.allows(site, sender: site + ".evil.test", main: true, active: true, text: "unread"))
        #expect(
            !PageSignals.allows(
                site, sender: site, main: true, active: true, text: String(repeating: "x", count: 100000)))
    }

    @Test func `Each verified host and each ordinary space has a separate flood limit`() {
        let model = SiteNotificationsModel()
        let now = ContinuousClock.now
        #expect(model.admit(site: "a.example", now: now))
        for _ in 0..<100 { #expect(!model.admit(site: "a.example", now: now)) }
        for host in ["b.example", "c.example", "d.example"] { #expect(model.admit(site: host, now: now)) }
        #expect(!model.admit(site: "e.example", now: now))
        #expect(model.admit(site: "a.example", now: now.advanced(by: .seconds(60))))
    }

    @Test func `The thirteenth watcher waits for a free slot before installing`() async {
        let model = SiteNotificationsModel()
        let pages = (0...12).map { _ in FakePage.website().navigation }
        var installs = 0
        for page in pages {
            page.showingAlerts = true
            page.runningScripts = true
            page.canAnswer = { true }
            page.installSignals = { _, _ in
                installs += 1; return true
            }
            await model.allow(page)
        }
        #expect(model.count == 12)
        #expect(!model.hasRoom)
        #expect(installs == 12)
        #expect(pages[12].alertsDenied && !pages[12].alertsActive)
        pages[0].endAlerts()
        #expect(model.hasRoom)
        await model.allow(pages[12])
        #expect(pages[12].alertsActive && !pages[12].alertsDenied)
        #expect(installs == 13)
        for page in pages { page.endAlerts() }
        #expect(model.count == 0)
    }

    @Test func `Closing a watched document invalidates both callbacks`() async {
        let model = SiteNotificationsModel()
        let page = FakePage.website().navigation
        page.showingAlerts = true
        page.runningScripts = true
        page.canAnswer = { true }
        var closed = false
        page.installSignals = { [weak page] _, _ in
            page?.cancelSignals = { closed = true }; return true
        }
        await model.allow(page)
        #expect(model.count == 1 && page.alertsActive)
        page.reset()
        #expect(closed && model.count == 0 && !page.alertsActive && page.alertToken == nil)
    }
}
