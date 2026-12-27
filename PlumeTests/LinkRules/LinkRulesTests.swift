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
        await model.forget(space: gone)
        #expect(model.rows == [kept])
        await model.forget(space: gone)
        #expect(model.rows == [kept])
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
