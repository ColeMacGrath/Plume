import Foundation
import Testing
@testable import Plume

/// Covers the hidden word, which only a person can type.
struct GameWordTests {
    @Test(arguments: ["plume:play", " plume:play ", "Plume:Play"])
    func `The word opens the game`(typed: String) { #expect(GameWord.matches(typed)) }

    @Test(
        arguments: [
            "", "plume", "plume:", "plume:play/", "plume:play?x=1", "plume://play", "plume:play plume:play",
            "https://plume:play@example.com", "https://site.example/plume:play", "plume:play\nplume:play",
            "plume\u{200b}:play", "рlume:play", "web+plume:play", String(repeating: " ", count: 60) + "plume:play",
        ])
    func `Anything else doesn’t`(typed: String) { #expect(!GameWord.matches(typed)) }

    /// Links, other apps, extensions and pages all pass through ``WebAddress``.
    @Test func `The word is never an address`() throws {
        let url = try #require(URL(string: "plume:play"))
        #expect(WebAddress(url) == nil)
        #expect(AddressInput.destination("plume:play") == nil)
    }

    /// A registered link kind would let a website or another app open the game.
    @Test func `Plume registers no link of its own for it`() {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() }
        #expect(!schemes.contains("plume"))
    }
}
