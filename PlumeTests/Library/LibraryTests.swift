import Foundation
import SwiftData
import Testing

@testable import Plume

/// Checks the boundary between ordinary spaces and private browsing.
struct LibraryTests {
    @Test func `An older lowercase identifier still blocks duplicate inserts`() async throws {
        let id = UUID()
        let store = LocalStorage(temporary: true, initialSpace: id)
        let first = LibraryEntry(address: "https://example.com/", title: "Older")
        let latest = LibraryEntry(address: "https://example.com/new", title: "Latest")
        try await store.seedBlocks(space: id, first: first, latest: latest)
        await #expect(throws: LocalStorage.Failure.invalid) {
            try await store.append([first], to: .history, in: id)
        }
        #expect(try await store.search("", in: .history, space: id) == [latest, first])
        _ = try await store.exportBackup(windows: [])
    }

    @Test func `An oversized index is rejected before a miss`() throws {
        let entry = LibraryEntry(address: "https://example.com/", title: "Page")
        let block = try LibraryBlock(space: UUID(), collection: .history, position: 1, entries: [entry])
        block.index = Data(repeating: 1, count: 4 * 1024 * 1024 + 1)
        #expect(throws: LocalStorage.Failure.invalid) { try block.mayContain(Data("missing".utf8)) }
    }

    @Test func `A full block of maximum size pictures survives reopening and site deletion`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Pictures.store")
        let id = UUID()
        let image = Data(repeating: 255, count: 65536)
        let items = (0..<LibraryBlock.capacity).map { index in
            LibraryEntry(address: "https://example.com/", title: "Image \(index)", date: .distantPast, picture: image)
        }
        try await LocalStorage(location: file, initialSpace: id).append(items, to: .history, in: id)
        let reader = LocalStorage(location: file)
        let latest = try await reader.search("", in: .history, space: id, limit: 1)
        #expect(latest.first == items.last)
        try await reader.eraseHistory(in: id, authority: "example.com")
        #expect(try await reader.search("", in: .history, space: id).isEmpty)
    }

    @Test(arguments: [Date.distantPast.addingTimeInterval(-1), Date.distantFuture.addingTimeInterval(1)])
    func `Visits cannot fall outside the deletion range`(date: Date) async throws {
        let id = UUID()
        let store = LocalStorage(temporary: true, initialSpace: id)
        let entry = LibraryEntry(address: "https://example.com/", title: "Invalid", date: date, picture: Data([1]))
        await #expect(throws: LocalStorage.Failure.invalid) {
            try await store.append([entry], to: .history, in: id)
        }
        #expect(try await store.search("", in: .history, space: id).isEmpty)
    }

    @Test func `An in-memory library keeps bookmarks after history deletion`() async throws {
        let store: any LibraryStore = FakeLibraryStore()
        let space = UUID()
        let item = LibraryEntry(address: "https://example.com/", title: "Test")
        try await store.append([item], to: .history, in: space)
        try await store.append([item], to: .bookmarks, in: space)
        try await store.eraseHistory(in: space, authority: "example.com", since: .distantPast)
        #expect(try await store.search("", in: .history, space: space, limit: 1).isEmpty)
        #expect(try await store.search("test", in: .bookmarks, space: space, limit: 1) == [item])
    }

    @Test func `Deleting a site keeps other dates spaces and bookmarks`() async throws {
        let store = LocalStorage(temporary: true)
        let a = UUID()
        let b = UUID()
        try await store.saveSpace(SpaceDetails(id: a, name: "One", position: 0))
        try await store.saveSpace(SpaceDetails(id: b, name: "Two", position: 1))
        let date = Date(timeIntervalSinceReferenceDate: 1000)
        let entry = LibraryEntry(
            address: "https://example.com/page", title: "Teal", date: date, picture: Data([1, 2, 3]))
        let old = LibraryEntry(address: entry.address, title: "Older", date: .distantPast)
        let other = LibraryEntry(address: "https://example.com.evil.test/", title: "Other")
        try await store.append([old, entry, other], to: .history, in: a)
        try await store.append([entry], to: .bookmarks, in: a)
        try await store.append([entry], to: .history, in: b)
        #expect(try await store.search("TEAL", in: .history, space: a) == [entry])
        try await store.eraseHistory(in: a, authority: "example.com", since: date)
        #expect(try await store.search("", in: .history, space: a) == [other, old])
        #expect(try await store.search("", in: .history, space: b) == [entry])
        #expect(try await store.search("", in: .bookmarks, space: a) == [entry])
    }

    @Test(arguments: ["spoof\u{202e}txt", "false\nlabel", String(repeating: "a", count: 1025)])
    func `Unsafe titles cannot reach the index`(title: String) {
        let item = LibraryEntry(address: "https://example.com/", title: title)
        #expect(throws: LocalStorage.Failure.invalid) { try item.validate() }
    }

    @Test func `Private requests never create a database`() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = LocalStorage(location: url)
        let entry = LibraryEntry(address: "https://example.com/", title: "Article")
        await #expect(throws: LocalStorage.Failure.privateSession) { try await store.saveSpace(nil) }
        await #expect(throws: LocalStorage.Failure.privateSession) {
            try await store.append([entry], to: .history, in: nil)
        }
        await #expect(throws: LocalStorage.Failure.privateSession) { try await store.eraseHistory(in: nil) }
        #expect(try await store.search("", in: .history, space: nil).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path()))
    }

    @Test(arguments: ["file:///sample", "javascript:void(0)", "https://user@example.com", "https://example.com:0"])
    func `A rejected record leaves no partial batch`(address: String) async throws {
        let store = LocalStorage(temporary: true)
        let space = UUID()
        try await store.saveSpace(SpaceDetails(id: space, name: "Sample", position: 0))
        let first = LibraryEntry(address: "https://example.com/", title: "First")
        let invalid = LibraryEntry(address: address, title: "Second")
        await #expect(throws: LocalStorage.Failure.invalid) {
            try await store.append([first, invalid], to: .history, in: space)
        }
        #expect(try await store.search("", in: .history, space: space).isEmpty)
    }

    @Test func `Search scans one hundred thousand saved visits off the main actor`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Library.store")
        let space = UUID()
        do {
            let writer = LocalStorage(location: file, initialSpace: space)
            for batch in 0..<100 {
                let values = (0..<1000).map { offset in
                    let index = batch * 1000 + offset
                    return LibraryEntry(
                        address: "https://example.com/articles/\(index)/", title: "Field notes on migration \(index)")
                }
                try await writer.append(values, to: .history, in: space)
            }
        }
        let reader = LocalStorage(location: file)
        let first = try await reader.search("ARTICLES/0/", in: .history, space: space)
        #expect(first.map(\.title) == ["Field notes on migration 0"])
        let latest = try await reader.search("field", in: .history, space: space)
        #expect(latest.count == 20)
        #expect(latest.first?.title == "Field notes on migration 99999")
        var times: [Duration] = []
        for _ in 0..<7 {
            let start = ContinuousClock.now
            let matches = try await reader.search("nonexistent", in: .history, space: space)
            times.append(start.duration(to: .now))
            #expect(matches.isEmpty)
        }
        #expect(times.sorted()[3] < .milliseconds(50))
    }

    @Test(arguments: [false, true])
    func `Duplicate entries cannot prevent subsequent backup`(separate: Bool) async throws {
        let space = UUID()
        let store = LocalStorage(temporary: true, initialSpace: space)
        let item = LibraryEntry(address: "https://example.com/", title: "Original")
        if separate { try await store.append([item], to: .history, in: space) }
        let items = separate ? [item] : [item, item]
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.append(items, to: .history, in: space) }
        #expect(try await store.search("", in: .history, space: space).count == (separate ? 1 : 0))
        _ = try await store.exportBackup(windows: [])
    }

    @Test func `A malformed block cannot supply a search result`() throws {
        let invalid = LibraryEntry(address: "file:///sample", title: "Fake")
        let block = try LibraryBlock(space: UUID(), collection: .history, position: 1, entries: [invalid])
        #expect(throws: LocalStorage.Failure.invalid) { try block.entries() }
    }
}

extension LocalStorage {
    fileprivate func seedBlocks(space: UUID, first: LibraryEntry, latest: LibraryEntry) throws {
        let context = try context()
        let older = try LibraryBlock(space: space, collection: .history, position: 1, entries: [first])
        older.identities = try JSONEncoder().encode([first.id.uuidString.lowercased()])
        context.insert(older)
        context.insert(try LibraryBlock(space: space, collection: .history, position: 2, entries: [latest]))
        try context.save()
    }
}
