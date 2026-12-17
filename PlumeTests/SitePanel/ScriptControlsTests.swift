import Foundation
import Testing

@testable import Plume

/// Tests space ownership and the distinction between current and saved choices.
@MainActor struct ScriptControlsTests {
    @Test(arguments: [true, false])
    func `A covered page loses capture and cannot use saved decisions`(answered: Bool) throws {
        let windows = WindowSessions(testing: ScriptPolicy())
        let permissions = windows.permissions
        let page = PageNavigation()
        let site = "birds.example"
        let url = try #require(URL(string: "https://birds.example"))
        page.location = .web(try #require(WebAddress(url)), secure: true)
        page.canAnswer = { true }
        permissions.attach(page)
        var stops = 0
        page.stopCapture = { stops += 1 }
        let request = try #require(
            DeviceRequest(location: page.location, origin: site, frame: site, embedded: false, resource: .both))
        var replies = [Bool]()
        permissions.request(request, on: page) { replies.append($0) }
        if answered {
            permissions.answer(try #require(permissions.question), on: page, allow: true)
            page.authorize(request)
        }
        permissions.showingQuitWarning = true
        #expect(stops == (answered ? 1 : 0))
        #expect(permissions.prompt(for: page) == nil)
        permissions.request(request, on: page) { replies.append($0) }
        #expect(replies == [answered, false])
        permissions.showingQuitWarning = false
        if answered {
            permissions.request(request, on: page) { replies.append($0) }
            #expect(replies == [true, false, true])
        }
    }

    @Test(arguments: ["extra.example", "saved0.example"])
    func `At capacity both saved and temporary restrictions can be removed`(first: String) async {
        var stored = Set((0..<10000).map { "saved\($0).example" })
        let rules = ScriptPolicy(
            read: { stored },
            write: { sites in
                #expect(sites.count <= 10000)
                stored = sites
            })
        await rules.prepare()
        for site in ["extra.example", "last.example"] {
            rules.set(site, allow: false)
            await rules.flush()
        }
        #expect(rules.unsavedBlocks.count == 2)
        #expect(!rules.allows("extra.example"))
        #expect(!rules.allows("last.example"))
        for site in [first, first == "extra.example" ? "saved0.example" : "extra.example"] {
            rules.set(site, allow: true)
            await rules.flush()
            #expect(rules.allows(site))
            #expect(!stored.contains(site))
            #expect(!rules.allows("last.example"))
        }
        rules.set("last.example", allow: false)
        await rules.flush()
        #expect(rules.unsavedBlocks.isEmpty)
        #expect(stored.count == 10000)
        #expect(stored.contains("last.example"))
    }

    @Test func `A failed block still protects the next page`() async throws {
        let rules = ScriptPolicy(write: { _ in
            await Task.yield()
            throw LocalStorage.Failure.invalid
        })
        let windows = WindowSessions(testing: rules)
        await rules.prepare()
        let url = try #require(URL(string: "https://birds.example/"))
        try #require(ScriptPolicy.allows(url, using: rules))
        rules.set("birds.example", allow: false)
        await rules.prepare()
        #expect(!ScriptPolicy.allows(url, using: rules))
        #expect(!rules.canResume("birds.example"))
        #expect(!ScriptPolicy.accepts(url, using: rules, enabled: true))
        await windows.prepareToQuit()
        #expect(!rules.allows("birds.example"))
        #expect(rules.allows("nest.example"))
        #expect(rules.unsavedBlocks == ["birds.example"])
    }

    @Test func `Retry saves all temporary blocks in this space`() async throws {
        var fail = true
        var saved = Set<String>()
        let rules = ScriptPolicy(write: { sites in
            if fail { throw LocalStorage.Failure.invalid }
            saved = sites
        })
        await rules.prepare()
        for site in ["birds.example", "nest.example"] {
            rules.set(site, allow: false)
            await rules.flush()
        }
        try #require(rules.unsavedBlocks.count == 2)
        fail = false
        rules.set("birds.example", allow: false)
        await rules.flush()
        #expect(rules.unsavedBlocks.isEmpty)
        #expect(rules.failedSite == nil)
        #expect(saved == ["birds.example", "nest.example"])
    }

    @Test(arguments: ["reload", "quit"])
    func `A pending block finishes before the next action`(action: String) async throws {
        var stored = Set<String>()
        let rules = ScriptPolicy(write: { sites in
            await Task.yield()
            stored = sites
        })
        let windows = WindowSessions(testing: rules)
        await rules.prepare()
        rules.set("birds.example", allow: false)
        #expect(rules.saving)
        if action == "quit" {
            await windows.prepareToQuit()
        } else {
            await rules.prepare()
        }
        #expect(stored == ["birds.example"])
        #expect(!rules.allows("birds.example"))
        #expect(!rules.saving)
    }

    @Test func `A site decision survives reopening only its own space`() async throws {
        let first = UUID()
        let second = UUID()
        let store = LocalStorage(temporary: true, initialSpace: first)
        try await store.saveSpace(SpaceDetails(id: second, name: "Second", position: 1))
        let rules = WindowSessions.scriptPolicy(for: first, store: store)
        await rules.prepare()
        rules.set("birds.example", allow: false)
        await rules.flush()
        #expect(!rules.allows("birds.example"))
        #expect(rules.allows("birds.example:8443"))
        let reopened = WindowSessions.scriptPolicy(for: first, store: store)
        let other = WindowSessions.scriptPolicy(for: second, store: store)
        await reopened.prepare()
        await other.prepare()
        #expect(!reopened.allows("birds.example"))
        #expect(other.allows("birds.example"))
        reopened.set("birds.example", allow: true)
        await reopened.flush()
        #expect(reopened.allows("birds.example"))
        #expect(try await store.spaces().first?.blockedScripts.isEmpty == true)
    }

    @Test func `Failed writes preserve a block and lookups reuse loaded rules`() async throws {
        var reads = 0
        let rules = ScriptPolicy(
            read: {
                reads += 1
                return ["birds.example"]
            }, write: { _ in throw LocalStorage.Failure.invalid })
        await rules.prepare()
        rules.set("birds.example", allow: true)
        await rules.flush()
        #expect(rules.failedSite == "birds.example")
        #expect(!rules.allows("birds.example"))
        for _ in 0..<100 {
            await rules.prepare()
            #expect(rules.allows("notes.example"))
        }
        #expect(reads == 1)
    }
}
