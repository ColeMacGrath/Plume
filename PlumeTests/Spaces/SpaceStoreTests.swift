import Foundation
import Testing

@testable import Plume

/// Checks that registering a returning profile preserves its restrictions.
struct SpaceStoreTests {
    /// The first use of a database registers its first space, whatever that use is.
    @Test func `One space can be read and changed before anything else opened the database`() async throws {
        let initial = UUID()
        #expect(try await LocalStorage(temporary: true, initialSpace: initial).space(initial).id == initial)
        let store = LocalStorage(temporary: true, initialSpace: initial)
        try await store.updateAutoplay(["media.example"], in: initial)
        #expect(try await store.space(initial).autoplaySites == ["media.example"])
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.space(UUID()) }
    }

    @Test func `Changing order preserves the latest script blocks and rejects duplicate names`() async throws {
        let initial = UUID()
        let store = LocalStorage(temporary: true, initialSpace: initial)
        let first = try #require(try await store.spaces().first)
        let second = SpaceDetails(id: UUID(), name: "Studio", position: 1, tint: .iris)
        let entries = [SpaceListing(first), SpaceListing(second)]
        try await store.saveDirectory(entries, removing: nil, windows: [])
        try await store.updateAutoplay(["media.example"], in: second.id)
        try await store.updateDownloads(["files.example"], in: second.id)
        try await store.updateScripts(["example.com"], in: second.id)
        try await store.saveDirectory(Array(entries.reversed()), removing: nil, windows: [])
        let updated = try await store.spaces()
        #expect(updated.map(\.id) == [second.id, initial])
        #expect(updated.first?.blockedScripts == ["example.com"])
        #expect(updated.first?.autoplaySites == ["media.example"])
        #expect(updated.last?.autoplaySites.isEmpty == true)
        #expect(updated.first?.downloadSites == ["files.example"])
        #expect(updated.last?.downloadSites.isEmpty == true)
        #expect(updated.first?.tint == .iris)
        var copy = entries
        copy[0].name = "STUDIO"
        #expect(!SpaceListing.valid(copy))
        copy[0].name = "Personal\u{202e}A"
        #expect(!SpaceListing.valid(copy))
        try await store.saveDirectory([entries[0]], removing: second.id, windows: [])
        #expect(try await store.spaces() == [first])
    }

    @Test func sharedAppearanceKeepsLocalRestrictions() async throws {
        let id = UUID()
        let store = LocalStorage(temporary: true, initialSpace: id)
        try await store.updateScripts(["birds.example"], in: id)
        let before = try await store.sharedItems(initial: id)
        var next = before
        next[0].tint = SpaceTint(red: 0.5, green: 1, blue: 0.25)
        let leaf = try #require(SpaceIcon(rawValue: "leaf.fill"))
        next[0].icon = leaf
        try await store.installShared(initial: id, previous: before, next: next)
        #expect(try await store.sharedItems(initial: id) == next)
        #expect(try await store.space(id).blockedScripts == ["birds.example"])
        await #expect(throws: SyncIssue.busy) {
            try await store.installShared(initial: id, previous: before, next: before)
        }
    }

    @Test func `Secondary tabs require their own space before and after import`() async throws {
        let first = UUID()
        let second = UUID()
        let window = UUID()
        let source = LocalStorage(temporary: true, initialSpace: first)
        let icon = try #require(SpaceIcon(rawValue: "🎨"))
        let tint = SpaceTint(red: 0.7, green: 0.6, blue: 0.9)
        try await source.saveSpace(SpaceDetails(id: second, name: "Studio", position: 1, tint: tint, icon: icon))
        let original = TabSession.initial
        try await source.writeWindow(original, window: window, owner: second)
        await #expect(throws: (any Error).self) { try await source.load(window) }
        await #expect(throws: (any Error).self) { try await source.save(.initial, for: window) }
        let data = try await source.exportBackup(windows: .windows([]), initial: first) {
            $0 == second ? .windows([window]) : .windows([])
        }
        let target = LocalStorage(temporary: true)
        let imported = try await target.restoreBackup(data)
        #expect(imported.windows.isEmpty)
        let pending = try #require(try await target.registration())
        let owner = try #require(pending.secondary.keys.first)
        #expect(owner != second && owner != imported.initial)
        #expect(pending.secondary[owner] == [window])
        let studio = try await target.space(owner)
        #expect(studio.icon == icon && studio.tint == tint)
        let primary = try #require(imported.initial)
        #expect(try await target.space(primary).icon == nil)
        #expect(try await target.readWindow(window, owner: owner) == original)
        await #expect(throws: (any Error).self) { try await target.load(window) }
    }

    @Test func `Ciphertext cannot move between spaces or fall back to clear text`() async throws {
        try await Self.verifySpaceEnvelope()
    }

    @concurrent private static func verifySpaceEnvelope() async throws {
        let details = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        let key = try FakeStorageKeys().create()
        let legacy = try SpaceArchive(details)
        let row = try SpaceArchive(details, key: key)
        #expect(try row.read(key: key) == details)
        row.id = UUID()
        #expect(throws: (any Error).self) { try row.read(key: key) }
        #expect(throws: (any Error).self) { try legacy.read(key: key) }
    }

    #if os(macOS)
        @Test func `Vertical scrolling stays in the list and one horizontal swipe moves once`() {
            var vertical = SpaceSwipe()
            #expect(vertical.advance(dx: 4, dy: 25) == 0)
            #expect(vertical.advance(dx: 90, dy: 0) == 0)
            var horizontal = SpaceSwipe()
            #expect(horizontal.advance(dx: -30, dy: 2) == 0)
            #expect(horizontal.advance(dx: -28, dy: 0) == 1)
            #expect(horizontal.advance(dx: -63, dy: 1) == 0)
        }
    #endif

    @Test func `A space fits ten thousand maximum length authorities and rejects excess bytes`() async throws {
        try await Self.verifyMaximumSpace()
    }

    @concurrent private static func verifyMaximumSpace() async throws {
        let label = String(repeating: "a", count: 63)
        let prefix = String(repeating: "b", count: 58)
        let suffix = "." + label + "." + label + "." + String(repeating: "c", count: 61) + ":65535"
        let rules = Set((10000..<20000).map { prefix + String($0) + suffix })
        let space = SpaceDetails(
            id: UUID(), name: String(repeating: "/", count: 256), position: 999, blockedScripts: rules)
        let key = try FakeStorageKeys().create()
        let row = try SpaceArchive(space, key: key)
        #expect(try row.read(key: key) == space)
        row.payload = Data(repeating: 32, count: 3 * 1024 * 1024 + 1)
        #expect(throws: LocalStorage.Failure.invalid) { try row.read(key: key) }
    }

    @Test func `Duplicate script rules cannot silently collapse when decoding`() throws {
        let id = UUID()
        let key = try FakeStorageKeys().create()
        let row = try SpaceArchive(SpaceDetails(id: id, name: "Test", position: 0), key: key)
        row.payload = Data(
            """
            {"id":"\(id.uuidString)","name":"Test","position":0,"blockedScripts":["example.com","example.com"]}
            """.utf8)
        row.payload = try key.seal(row.payload, for: "space.\(id.uuidString)")
        #expect(throws: LocalStorage.Failure.invalid) { try row.read(key: key) }
    }

    @Test func `An in-memory space store rejects private writes`() async throws {
        let store: any SpaceStore = FakeSpaceStore()
        let item = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        try await store.saveSpace(item)
        await #expect(throws: LocalStorage.Failure.privateSession) { try await store.saveSpace(nil) }
        #expect(try await store.spaces() == [item])
    }

    @Test func `Reopening an existing profile keeps its name and rules`() async throws {
        let id = UUID()
        let store = LocalStorage(temporary: true, initialSpace: id)
        let existing = try await store.spaces()
        #expect(existing.map(\.id) == [id])
        var details = SpaceDetails(id: id, name: "Reading", position: 1, blockedScripts: ["example.com:8443"])
        try await store.saveSpace(details)
        #expect(try await store.spaces() == [details])
        details.blockedScripts.insert("example.com/other")
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.saveSpace(details) }
        #expect(try await store.spaces().first?.blockedScripts == ["example.com:8443"])
    }
}
