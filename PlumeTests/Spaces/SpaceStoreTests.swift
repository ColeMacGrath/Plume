import Foundation
import Testing

@testable import Plume

/// Checks that registering a returning profile preserves its restrictions.
struct SpaceStoreTests {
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
        let row = try SpaceArchive(space)
        #expect(try row.read() == space)
        row.payload = Data(repeating: 32, count: 3 * 1024 * 1024 + 1)
        #expect(throws: LocalStorage.Failure.invalid) { try row.read() }
    }

    @Test func `Duplicate script rules cannot silently collapse when decoding`() throws {
        let id = UUID()
        let row = try SpaceArchive(SpaceDetails(id: id, name: "Test", position: 0))
        row.payload = Data(
            """
            {"id":"\(id.uuidString)","name":"Test","position":0,"blockedScripts":["example.com","example.com"]}
            """.utf8)
        #expect(throws: LocalStorage.Failure.invalid) { try row.read() }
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
