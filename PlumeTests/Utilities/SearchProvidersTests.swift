import Foundation
import Testing

@testable import Plume

/// Checks that Plume never replaces a search engine someone chose with another one.
@MainActor struct SearchProvidersTests {
    private static let key = "protected.search.providers.v1"

    @Test func `A new installation starts with Google and keeps a choice`() throws {
        let suite = "search-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = SearchProviders(defaults: defaults)
        #expect(first.choice == "g" && !first.needsChoice)
        first.choice = "d"
        #expect(SearchProviders(defaults: defaults).choice == "d")
    }

    @Test(arguments: [Data([1, 2, 3]), "text"] as [any Sendable])
    func `An unreadable choice searches nowhere until someone chooses again`(stored: any Sendable) throws {
        let suite = "search-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        SearchProviders(defaults: defaults).choice = "d"
        let sealed = try #require(defaults.data(forKey: Self.key))
        defaults.set(stored, forKey: Self.key)
        let providers = SearchProviders(defaults: defaults)
        // Suggestions go to Google only while Google is the choice.
        #expect(providers.needsChoice && providers.choice.isEmpty)
        #expect(providers.provider(for: "birds of the bay") == nil && providers.resolve("birds of the bay") == nil)
        #expect(providers.lacksEngine(for: "birds of the bay") && providers.refusals == 0)
        #expect(providers.submitted("birds of the bay") == nil && providers.refusals == 1)

        // Addresses and an engine named in the line work as always, and nothing asks about them.
        #expect(providers.submitted("shore.example")?.authority == "shore.example")
        #expect(providers.submitted(":d birds")?.authority == "duckduckgo.com")
        #expect(providers.submitted("javascript://x") == nil && providers.submitted(":nope birds") == nil)
        #expect(providers.refusals == 1)
        // Looking never replaces what is stored.
        #expect(defaults.data(forKey: Self.key) != sealed)
        #expect(SearchProviders(defaults: defaults).needsChoice)

        // The key can arrive late. Then the choice is simply there again.
        defaults.set(sealed, forKey: Self.key)
        #expect(providers.submitted("birds of the bay")?.authority == "duckduckgo.com" && !providers.needsChoice)

        defaults.set(stored, forKey: Self.key)
        let again = SearchProviders(defaults: defaults)
        again.choice = "b"
        #expect(!again.needsChoice && again.resolve("birds of the bay")?.address.authority == "search.brave.com")
        #expect(SearchProviders(defaults: defaults).choice == "b")
    }
}
