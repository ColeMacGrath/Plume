import Foundation
import Testing
import XPC

@testable import Plume

/// Checks engine routing, privacy boundaries, and malformed replies without a live site.
@MainActor struct ChromiumTests {
    @Test func engineRules() throws {
        let first = EngineChoice(available: true)
        let second = EngineChoice(available: true)
        let address = try #require(AddressInput.destination("coast.example"))
        let port = try #require(AddressInput.destination("https://coast.example:444"))
        first.standard = .chromium
        first.set(.webKit, for: "coast.example")
        #expect(first.engine(for: address) == .webKit)
        #expect(first.engine(for: port) == .chromium)
        #expect(second.engine(for: port) == .webKit)
        #expect(first.engine(for: nil) == .webKit)
        first.set(nil, for: "coast.example")
        #expect(first.engine(for: address) == .chromium)
        #expect(EngineChoice(available: false).engine(for: address) == .webKit)
    }

    @Test func submittedSiteOverride() async throws {
        let storage = WebKitStorage()
        let first = try #require(AddressInput.destination("coast.example"))
        let next = try #require(AddressInput.destination("https://other.example/path"))
        storage.engines.set(.chromium, for: next.authority)
        var loads: [WebAddress?] = []
        let tabs = TabsModel(store: nil, usesStartPage: true) { request in
            loads.append(request.address)
            let page = FakeTabPage()
            page.navigation.privacyStore = storage
            return page
        }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        try #require(tabs.visitFromStart(first))
        let original = try #require(tabs.current?.navigation)
        original.location = .web(first, secure: true)
        #expect(original.routeSubmission?(next) == true)
        #expect(loads == [first, next])
        #expect(original.routeSubmission?(next) == false)
    }

    @Test func deniedInput() throws {
        var raw = XPCDictionary()
        raw["value"] = Double.infinity
        raw["devices"] = Int64(4)
        raw["name"] = String(repeating: "é", count: 300)
        let event = ChromiumEvent(ChromiumSnapshot(raw))
        #expect(event.number("value", in: 0...1) == nil)
        #expect(event.integer("devices", in: 1...3) == nil)
        #expect(event.string("name", limit: 512) == nil)
        #expect(ChromiumPage.reason(-202) == .certificate)
        #expect(ChromiumPage.connection(-202) == .issuer)
        #expect(!ChromiumPage.permitsHTTP(-202))
        #expect(!ChromiumPage.permitsHTTP(-130))
        #expect(ChromiumPage.permitsHTTP(-102))
    }

    @Test func restrictions() async throws {
        let policy = ScriptPolicy(read: { ["coast.example:443"] }, write: { _ in throw LocalStorage.Failure.invalid })
        await policy.prepare()
        policy.set("other.example", allow: false)
        await policy.flush()
        #expect(policy.restricted == ["coast.example", "other.example"])
        let plain = try #require(URL(string: "http://another.example"))
        #expect(!ScriptPolicy.allows(plain, using: policy))
        #expect(!ScriptPolicy.allows(WebAddress.submitted(plain)?.url, using: nil))
    }
}
