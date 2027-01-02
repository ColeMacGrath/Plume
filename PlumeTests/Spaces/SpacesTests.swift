import Foundation
import Testing
@testable import Plume

/// Checks space selection and failure handling without website data.
@MainActor struct SpacesTests {
    @Test func spaceAppearanceRoundTrips() throws {
        let id = UUID()
        let legacy = Data(#"{"id":"\#(id)","name":"Home","position":0,"tint":"iris","blockedScripts":[]}"#.utf8)
        let old = try JSONDecoder().decode(SpaceDetails.self, from: legacy)
        #expect(old.tint == .iris && old.icon == nil)
        for tint in SpaceTint.allCases + [SpaceTint(red: 2, green: -1, blue: 0.5)] {
            let icon = try #require(SpaceIcon(rawValue: "leaf.fill"))
            let details = SpaceDetails(id: id, name: "Study", position: 1, tint: tint, icon: icon)
            let data = try JSONEncoder().encode(details)
            #expect(try JSONDecoder().decode(SpaceDetails.self, from: data) == details)
            #expect(SpaceListing(details).icon?.symbol == "leaf.fill")
        }
        #expect(SpaceTint(red: 2, green: -1, blue: 0.5).rawValue == "#ff0080")
    }

    @Test(arguments: ["⭐️", "🌿", "🇲🇽", "☀️", "👩🏽‍🚀", "👨‍👩‍👧‍👦", "1️⃣"])
    func keyboardEmojiSurviveStorage(_ value: String) throws {
        let icon = try #require(SpaceIcon(rawValue: value))
        #expect(icon.emoji == value && icon.symbol == nil)
    }

    @Test(arguments: ["", "abc", "🍐🍊", "apple.logo", "iphone", "1", "4️", "⭐︎", "🌿\u{202e}", "🌿\u{200d}", "🔴\u{0300}"])
    func untrustedSpaceIconsAreRejected(_ value: String) throws {
        let input = try JSONEncoder().encode(value)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SpaceIcon.self, from: input) }
    }

    @Test(arguments: ["#abc", "#ff00ff00", "#-fffff", "ffabcd", "bogus", "#ff00fg"])
    func malformedSpaceColorsAreRejected(_ value: String) throws {
        let input = try JSONEncoder().encode(value)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SpaceTint.self, from: input) }
    }

    @Test func `Selecting one space leaves the other stores unopened`() {
        let stores = (0..<100).map { _ in FakeWebsiteStorage { FakePage() } }
        let spaces = stores.map { SpacesModel(storage: $0) }
        #expect(stores.allSatisfy { $0.requests == 0 })
        _ = spaces[42].page(restoring: PageRestoration(address: nil))
        #expect(stores[42].requests == 1)
        #expect(stores.reduce(0) { $0 + $1.requests } == 1)
    }

    @Test func `Failed removal can be retried and completion is idempotent`() async throws {
        let store = FakeWebsiteStorage { FakePage() }
        let space = SpacesModel(storage: store)
        store.failure = WebKitStorage.Failure.inUse
        await #expect(throws: WebKitStorage.Failure.inUse) { try await space.remove() }
        #expect(!space.removing)
        #expect(!space.removed)
        store.failure = nil
        try await space.remove()
        try await space.remove()
        #expect(space.removed)
        #expect(store.removals == 2)
    }
}
