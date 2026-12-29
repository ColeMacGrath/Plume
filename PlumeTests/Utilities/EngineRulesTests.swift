import CryptoKit
import Foundation
import Testing

@testable import Plume

/// Checks per-site engine rules: parsing, subdomains, limits, storage and earlier hashed rules.
@MainActor struct EngineRulesTests {
    private func address(_ text: String) throws -> WebAddress {
        try #require(AddressInput.destination(text))
    }

    @Test(arguments: [
        ("example.com", "example.com"),
        ("  Example.COM  ", "example.com"),
        ("*.example.com", "example.com"),
        ("https://mail.example.com/inbox?x=1#top", "mail.example.com"),
        ("http://example.com/", "example.com"),
        ("example.com:443", "example.com"),
        ("example.com:8443", "example.com:8443"),
        ("192.168.1.20", "192.168.1.20"),
        ("[::1]:8443", "[::1]:8443"),
        ("bücher.example", "xn--bcher-kva.example"),
        ("localhost:8443", "localhost:8443"),
        ("https://medium.example/@writer", "medium.example"),
    ])
    func `Typed or pasted text names one HTTPS site`(input: String, site: String) {
        #expect(EngineChoice.site(from: input) == site)
    }

    @Test(arguments: [
        "", "   ", "ftp://example.com", "javascript:alert(1)", "https://user:secret@example.com",
        "exa mple.com", "example..com", "https//example.com", "https//user:pw@example.com", "-bad.example",
        "example.com:99999", "https://", "file:///etc/hosts",
        String(repeating: "a", count: 600),
    ])
    func `Malformed or credential-bearing text never becomes a rule`(input: String) {
        #expect(EngineChoice.site(from: input) == nil)
        let choice = EngineChoice(available: true)
        #expect(!choice.set(.chromium, for: input))
        #expect(choice.rules.isEmpty)
    }

    @Test(arguments: ["co.uk", "*.github.io", "https://com.au/", "CO.UK:8443", "local"])
    func `A rule can’t name a suffix that unrelated sites share`(input: String) {
        #expect(EngineChoice.site(from: input) == nil)
    }

    @Test func `The Page menu can name a single-label site that typing refuses`() throws {
        let choice = EngineChoice(available: true)
        #expect(EngineChoice.site(from: "nas") == nil)
        #expect(choice.set(.chromium, for: "nas"))
        #expect(choice.engine(for: try address("https://nas/")) == .chromium)
        #expect(!choice.set(.chromium, for: "user@nas"))
        #expect(!choice.set(.chromium, for: "nas/path"))
        #expect(!choice.set(.chromium, for: "NAS"))
    }

    /// The Page menu, an earlier list and an earlier hashed rule all reach the same lookup.
    @Test func `A rule for a shared suffix covers only the suffix itself`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let space = UUID()
        ProtectedPreference.write(
            ["github.io": EngineKind.chromium], key: "engineRules." + space.uuidString, in: defaults)
        let digest = Data(SHA256.hash(data: Data((space.uuidString + "|engine|co.uk").utf8))).base64EncodedString()
        ProtectedPreference.write([digest: EngineKind.chromium], key: "siteEngine." + space.uuidString, in: defaults)
        let choice = EngineChoice(space: space, defaults: defaults, available: true)
        #expect(choice.set(.chromium, for: "nas"))
        for site in ["github.io", "co.uk", "nas"] {
            #expect(choice.engine(for: try address("https://" + site + "/")) == .chromium)
        }
        for site in ["birds.github.io", "a.birds.github.io", "nests.co.uk", "printer.nas"] {
            #expect(choice.engine(for: try address("https://" + site + "/")) == .webKit)
            #expect(choice.inherited(for: site) == nil)
        }
        #expect(choice.set(.chromium, for: "birds.github.io"))
        #expect(choice.engine(for: try address("a.birds.github.io")) == .chromium)
        #expect(choice.engine(for: try address("nests.github.io")) == .webKit)
    }

    @Test func `A domain rule covers its subdomains and the most specific rule wins`() throws {
        let choice = EngineChoice(available: true)
        #expect(choice.set(.chromium, for: "example.com"))
        #expect(choice.set(.webKit, for: "docs.example.com"))
        func engine(_ text: String) throws -> EngineKind {
            let address: WebAddress = try #require(AddressInput.destination(text))
            return choice.engine(for: address)
        }
        #expect(try engine("example.com") == .chromium)
        #expect(try engine("mail.example.com") == .chromium)
        #expect(try engine("a.b.mail.example.com") == .chromium)
        #expect(try engine("docs.example.com") == .webKit)
        #expect(try engine("x.docs.example.com") == .webKit)
        #expect(try engine("notexample.com") == .webKit)
        #expect(try engine("example.com.evil.test") == .webKit)
        #expect(try engine("https://mail.example.com:8443") == .webKit)
        #expect(choice.match(for: "x.docs.example.com") == EngineRule(site: "docs.example.com", engine: .webKit))
        #expect(choice.inherited(for: "docs.example.com") == EngineRule(site: "example.com", engine: .chromium))
        #expect(choice.rule(for: "mail.example.com") == nil)
        #expect(choice.set(nil, for: "docs.example.com"))
        #expect(try engine("docs.example.com") == .chromium)
    }

    @Test func `A port or an IP address rule covers only that exact authority`() throws {
        let choice = EngineChoice(available: true)
        #expect(choice.set(.chromium, for: "example.com:8443"))
        #expect(choice.set(.chromium, for: "10.0.0.5"))
        #expect(choice.engine(for: try address("https://example.com:8443")) == .chromium)
        #expect(choice.engine(for: try address("https://a.example.com:8443")) == .webKit)
        #expect(choice.engine(for: try address("example.com")) == .webKit)
        #expect(choice.inherited(for: "1.10.0.0.5") == nil)
        #expect(choice.match(for: "10.0.0.5")?.engine == .chromium)
    }

    @Test func `Rules list beside their subdomains and stop at the limit`() {
        let choice = EngineChoice(available: true)
        for site in ["zeta.example", "mail.alpha.example", "alpha.example", "beta.example"] {
            #expect(choice.set(.chromium, for: site))
        }
        #expect(choice.rules.map(\.site) == ["alpha.example", "mail.alpha.example", "beta.example", "zeta.example"])
        for index in choice.rules.count..<EngineChoice.limit {
            #expect(choice.set(.webKit, for: "site\(index).example"))
        }
        #expect(!choice.hasRoom)
        #expect(!choice.set(.webKit, for: "one-more.example"))
        #expect(choice.set(.webKit, for: "alpha.example"))
        #expect(choice.rule(for: "alpha.example") == .webKit)
        #expect(choice.set(nil, for: "beta.example"))
        #expect(choice.hasRoom)
    }

    @Test func `Unavailable Chromium opens everything in WebKit and refuses new Chromium rules`() throws {
        let choice = EngineChoice(available: false)
        #expect(!choice.set(.chromium, for: "example.com"))
        #expect(choice.engine(for: try address("example.com")) == .webKit)
        #expect(choice.set(nil, for: "example.com"))
    }

    @Test func `Rules persist sealed per space and clear with the space`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let space = UUID()
        let first = EngineChoice(space: space, defaults: defaults, available: true)
        #expect(first.set(.chromium, for: "tidal.example"))
        let restored = EngineChoice(space: space, defaults: defaults, available: true)
        #expect(restored.rules == [EngineRule(site: "tidal.example", engine: .chromium)])
        #expect(EngineChoice(space: UUID(), defaults: defaults, available: true).rules.isEmpty)
        #expect(EngineChoice(defaults: defaults, available: true).rules.isEmpty)
        let stored = String(describing: defaults.persistentDomain(forName: name))
        #expect(!stored.contains("tidal.example"))
        // A record moved to another space cannot authenticate there.
        let other = UUID()
        let sealed = try #require(defaults.data(forKey: "protected.engineRules." + space.uuidString))
        defaults.set(sealed, forKey: "protected.engineRules." + other.uuidString)
        #expect(EngineChoice(space: other, defaults: defaults, available: true).rules.isEmpty)
        restored.clear()
        #expect(EngineChoice(space: space, defaults: defaults, available: true).rules.isEmpty)
    }

    @Test func `An earlier hashed rule keeps working, then lists itself once its site opens`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let space = UUID()
        func digest(_ site: String) -> String {
            Data(SHA256.hash(data: Data((space.uuidString + "|engine|" + site).utf8))).base64EncodedString()
        }
        let legacy = [digest("coast.example"): EngineKind.chromium, digest("reef.example"): .chromium]
        ProtectedPreference.write(legacy, key: "siteEngine." + space.uuidString, in: defaults)
        let choice = EngineChoice(space: space, defaults: defaults, available: true)
        #expect(choice.rules.isEmpty)
        #expect(choice.unlisted == 2)
        #expect(choice.rule(for: "coast.example") == .chromium)
        #expect(choice.engine(for: try address("coast.example")) == .chromium)
        #expect(choice.rules == [EngineRule(site: "coast.example", engine: .chromium)])
        #expect(choice.unlisted == 1)
        let restored = EngineChoice(space: space, defaults: defaults, available: true)
        #expect(restored.rules.map(\.site) == ["coast.example"])
        #expect(restored.unlisted == 1)
        restored.forgetUnlisted()
        #expect(restored.unlisted == 0)
        #expect(restored.engine(for: try address("reef.example")) == .webKit)
        #expect(EngineChoice(space: space, defaults: defaults, available: true).unlisted == 0)
    }

    @Test func `A damaged or oversized saved list applies no rule`() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let space = UUID()
        let key = "engineRules." + space.uuidString
        ProtectedPreference.write(["https://user:pw@example.com": EngineKind.chromium], key: key, in: defaults)
        #expect(EngineChoice(space: space, defaults: defaults, available: true).rules.isEmpty)
        var many: [String: EngineKind] = [:]
        for index in 0...EngineChoice.limit { many["site\(index).example"] = .chromium }
        ProtectedPreference.write(many, key: key, in: defaults)
        #expect(EngineChoice(space: space, defaults: defaults, available: true).rules.isEmpty)
        defaults.set(Data("not sealed".utf8), forKey: "protected." + key)
        #expect(EngineChoice(space: space, defaults: defaults, available: true).rules.isEmpty)
    }
}
