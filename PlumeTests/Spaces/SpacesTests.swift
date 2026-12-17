import Foundation
import Testing
@testable import Plume

/// Checks space selection and failure handling without website data.
@MainActor struct SpacesTests {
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
