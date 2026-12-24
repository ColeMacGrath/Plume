import Foundation
import Testing
@testable import Plume

/// Checks when a refused request for protected playback may offer WebKit, without a website or an engine.
@MainActor struct PagePlaybackTests {
    private let storage = WebKitStorage(preview: UUID())
    private let site = "birds.example"

    /// A verified Chromium page that could move to WebKit.
    private func makePage(replace: @escaping (PageRestoration) -> Void = { _ in }) throws -> BrowserModel {
        try #require(ChromiumEngine.installed)
        let model = FakePage.website()
        let page = model.navigation
        page.engine = .chromium
        page.privacyStore = storage
        page.replacePage = replace
        page.canAnswer = { true }
        return model
    }

    @Test func `The offer waits for the page to finish loading and ends with its document`() throws {
        let page = try makePage().navigation
        page.progress = 0.4
        page.playback.refuse()
        #expect(page.playback.site == nil)
        page.progress = nil
        page.playback.finished()
        #expect(page.playback.site == site)
        page.replacedDocument()
        #expect(page.playback.site == nil)
        page.playback.finished()
        #expect(page.playback.site == nil)
    }

    @Test(arguments: ["nothing", "webKit", "insecure", "passive", "peek", "sign-in", "fixed", "failed"])
    func `Pages that can't or shouldn't move never ask`(state: String) throws {
        let page = try makePage().navigation
        if state != "nothing" {
            page.playback.refuse()
            try #require(page.playback.site == site)
        }
        let address = try #require(AddressInput.destination(site))
        switch state {
        case "webKit": page.engine = .webKit
        case "insecure": page.location = .web(address, secure: false)
        case "passive": page.passive = true
        case "peek": page.previewOnly = true
        case "sign-in": page.finishAuthentication = { _ in false }
        case "fixed": page.replacePage = nil
        case "failed": page.failure = .unreachable
        default: break
        }
        #expect(page.playback.site == nil)
    }

    @Test func `Not Now covers one site in every tab of the space and saves no rule`() throws {
        let first = try makePage().navigation
        let second = try makePage().navigation
        first.playback.refuse()
        second.playback.refuse()
        first.playback.decline("notes.example")
        #expect(first.playback.site == site)
        first.playback.decline(site)
        #expect(first.playback.site == nil)
        #expect(second.playback.site == nil)
        #expect(storage.engines.rules.isEmpty)
        second.location = .web(try #require(AddressInput.destination("notes.example")), secure: true)
        #expect(second.playback.site == "notes.example")
    }

    @Test(arguments: [false, true])
    func `Only a person's choice reopens the page and only Always saves a rule`(always: Bool) async throws {
        var requests: [PageRestoration] = []
        let model = try makePage { requests.append($0) }
        model.navigation.playback.refuse()
        #expect(requests.isEmpty)
        #expect(await model.reopenInWebKit(remember: always) { true })
        #expect(requests.map(\.engine) == [.webKit])
        #expect(requests.first?.address?.authority == site)
        #expect(storage.engines.rules == (always ? [EngineRule(site: site, engine: .webKit)] : []))
    }

    @Test(arguments: ["draft", "call", "stale", "full"])
    func `A page that can't reopen keeps its engine and its rules`(reason: String) async throws {
        let model = try makePage { _ in Issue.record("Unexpected engine switch") }
        model.navigation.playback.refuse()
        switch reason {
        case "draft": model.draft = "unsent"
        case "call": model.navigation.microphone = true
        case "full":
            for index in 0..<EngineChoice.limit { storage.engines.set(.webKit, for: "site\(index).example") }
            #expect(!model.canRememberEngine)
        default: break
        }
        let before = storage.engines.rules
        #expect(await !model.reopenInWebKit(remember: true) { reason != "stale" })
        #expect(storage.engines.rules == before)
        #expect(model.navigation.playback.site == site)
    }
}
