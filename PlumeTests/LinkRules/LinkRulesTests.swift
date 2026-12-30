import Foundation
import Testing
@testable import Plume

/// Ensures outside links cannot select a route by embedding a trusted name.
@MainActor struct LinkRulesTests {
    @Test func `Damaged rules cannot become an empty set of routes`() throws {
        #expect(try LocalStorage.linkEnvelope(nil) == nil)
        #expect(throws: LocalStorage.Failure.invalid) { try LocalStorage.linkEnvelope("invalid") }
        #expect(throws: LocalStorage.Failure.invalid) { try LocalStorage.linkEnvelope(Data(count: 27)) }
        #expect(throws: LocalStorage.Failure.invalid) { try LocalStorage.linkEnvelope(Data(count: 131101)) }
    }

    @Test func `Exact authorities never match subdomains ports lookalikes or text in a path`() async throws {
        let model = LinkRulesModel(storage: nil)
        await model.load()
        let target = LinkRule.Target.space(UUID())
        let rule = LinkRule(id: "example.com", target: target)
        await model.replace([rule])
        for text in [
            "example.com.evil.test", "sub.example.com", "example.com:443", "example.com:8443",
            "example.co", "evil.example/example.com", "evil.example/?to=example.com",
        ] {
            let url = try #require(URL(string: "https://" + text))
            let address = try #require(WebAddress(url))
            #expect(model.match(address) == nil)
        }
        for host in [
            "exаmple.com", "xn--exmple-4nf.com", "example.com.", "a@example.com", "127.0.0.1", "a.example/path",
        ] {
            #expect(LinkRule.domain(host) == nil)
        }
        #expect(LinkRule.domain("EXAMPLE.COM") == "example.com")
        let link = try #require(AddressInput.destination("example.com/path"))
        #expect(model.match(link) == target)
        await model.replace([rule, rule])
        #expect(model.rows == [rule])
        await model.replace([])
        #expect(model.match(link) == nil)
    }

    @Test func `A deleted space takes only its own rules with it`() async throws {
        let model = LinkRulesModel(storage: nil)
        let gone = UUID()
        let kept = LinkRule(id: "tides.example", target: .space(UUID()))
        await model.load()
        await model.replace([LinkRule(id: "birds.example", target: .space(gone)), kept])
        #expect(await model.forget(space: gone))
        #expect(model.rows == [kept])
        #expect(await model.forget(space: gone))
        #expect(model.rows == [kept])
    }

    /// A rule or a choice of a deleted space must not wait for someone to notice it.
    @Test func `What a deleted space leaves behind goes at the next start`() async throws {
        let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1))
        let keys = ["html.access.", "protected.hardening.", "spaceWindows."].map { $0 + studio.id.uuidString }
        let receipt = "hardening." + studio.id.uuidString
        defer {
            DecisionReceipt.refuse(studio.id, false)
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        }
        let root = WindowSessions(key: nil, store: FakeTabStore())
        await root.directory.load()
        let kept = root.directory.listings
        try #require(await root.directory.save(kept + [studio], removing: nil))
        await root.linkRules.load()
        await root.linkRules.replace([LinkRule(id: "birds.example", target: .space(studio.id))])
        for key in keys { UserDefaults.standard.set(Data([1]), forKey: key) }
        try DecisionReceipt.record(Data([1]), key: receipt)

        // The space is gone, but the Keychain refuses to forget its receipts.
        DecisionReceipt.refuse(studio.id, true)
        #expect(await root.directory.save(kept, removing: studio.id))
        #expect(!root.directory.failed && root.directory.cleanupPending && root.linkRules.rows.isEmpty)
        #expect(keys.allSatisfy { UserDefaults.standard.object(forKey: $0) == nil })
        #expect(try DecisionReceipt.exists(receipt))

        let second = WindowSessions(key: nil, store: FakeTabStore())
        await second.directory.load()
        #expect(second.directory.loaded && second.directory.cleanupPending)
        DecisionReceipt.refuse(studio.id, false)
        let third = WindowSessions(key: nil, store: FakeTabStore())
        await third.directory.load()
        #expect(third.directory.loaded && !third.directory.cleanupPending)
        #expect(try !DecisionReceipt.exists(receipt))
    }

    @Test func `Rules of another device can be removed after asking`() async throws {
        let key = LocalStorage.linkKey, previous = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(previous, forKey: key) }
        let foreign = LocalStorage(temporary: true, keys: FakeStorageKeys())
        try await foreign.saveLinks([LinkRule(id: "birds.example", target: .space(UUID()))])
        let storage = LocalStorage(temporary: true, keys: FakeStorageKeys())
        let model = LinkRulesModel(storage: storage)
        await model.load()
        // Nothing disappears by itself.
        try #require(model.isUnreadable && model.rows.isEmpty)
        #expect(UserDefaults.standard.data(forKey: key) != nil)
        // The sync tests that run meanwhile share these histories.
        await model.startOver(environments: [])
        #expect(model.ready && !model.failed && !model.isUnreadable && model.rows.isEmpty)
        #expect(UserDefaults.standard.object(forKey: key) == nil)
    }

    #if os(macOS)
        @Test(arguments: [
            ("/Applications/Example Browser.app", true), ("/Applications/Folder/Example.app", false),
            ("/tmp/Example.app", false), ("/Applications/../tmp/Example.app", false), ("/Applications/Example", false),
            ("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", true),
            ("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Other.app", false),
        ])
        func `Only apps directly in Applications can receive links`(path: String, accepted: Bool) {
            #expect(LinkApplications.installed(URL(filePath: path, directoryHint: .isDirectory)) == accepted)
        }
    #endif

    #if os(macOS)
        /// macOS names Safari by its place on the system volume, and a rule by its place in Applications.
        @Test func `Safari is recognized by its signature in both places`() async throws {
            let rule = URL(filePath: "/Applications/Safari.app", directoryHint: .isDirectory)
            let found = try #require(await LinkApplications.identify(rule))
            #expect(found == LinkBrowser(name: "Safari", identifier: "com.apple.Safari", team: "Apple"))
            let system = "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"
            #expect(await LinkApplications.identify(URL(filePath: system, directoryHint: .isDirectory)) == found)
        }
    #endif

    @Test func `An app path cannot escape the chosen directory`() {
        let app = LinkBrowser(name: "../Other", identifier: "org.example.other", team: "AAAAAAAAAA")
        #expect(!app.valid)
    }
}
