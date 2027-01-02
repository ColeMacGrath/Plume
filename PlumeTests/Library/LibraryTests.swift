import Foundation
import SwiftData
import Testing

@testable import Plume

/// Checks the boundary between ordinary spaces and private browsing.
struct LibraryTests {
    @MainActor
    @Test(arguments: [
        ("duckduckgo.com/?q=birds&source=sample#top", "duckduckgo.com/?q=birds"),
        ("search.brave.com/search?source=sample&q=birds", "search.brave.com/search?q=birds"),
        ("www.google.com.example/search?q=secret", "www.google.com.example/search"),
        ("www.google.com:8443/search?q=secret", "www.google.com:8443/search"),
        ("www.google.com/account?q=secret", "www.google.com/account"),
        ("www.google.com/search?q=one&%71=two", "www.google.com/search"),
        ("www.google.com/search?q=one&q=two", "www.google.com/search"),
        ("www.google.com/search?q=&token=secret", "www.google.com/search"),
        ("www.google.com/search?q=%FF", "www.google.com/search"),
        ("www.google.com/search?q=one;token=secret", "www.google.com/search"),
    ])
    func `History keeps only an unambiguous built-in search term`(input: String, expected: String) async throws {
        let space = UUID()
        let store = FakeLibraryStore()
        let recorder = try #require(LibraryModel(space: space, store: store))
        let url = try #require(URL(string: "https://" + input, encodingInvalidCharacters: false))
        recorder.record(try #require(WebAddress(url)), title: "Fixture")
        await recorder.flush()
        let visits = await store.search("", in: .history, space: space, limit: 1)
        #expect(visits.map(\.address) == ["https://" + expected])
    }

    @Test func `Erasing history also clears matching archived tabs and leaves bookmarks`() async throws {
        let store = FakeLibraryStore()
        let space = UUID()
        let entry = LibraryEntry(address: "https://shore.example/", title: "Tides")
        try await store.append([entry], to: .archive, in: space)
        try await store.append([entry], to: .bookmarks, in: space)
        try await store.eraseHistory(in: space, authority: "shore.example", since: .distantPast)
        #expect(await store.search("", in: .archive, space: space, limit: 1).isEmpty)
        #expect(await store.search("", in: .bookmarks, space: space, limit: 1) == [entry])
    }

    /// Plume can stop after the copy is saved and before the tab leaves its window.
    @Test(arguments: [true, false])
    @MainActor func `A tab archived twice is listed once`(sealed: Bool) async throws {
        let space = UUID()
        let store: any LibraryStore = sealed ? LocalStorage(temporary: true, initialSpace: space) : FakeLibraryStore()
        let access = LibraryAccess(store: store, space: space)
        let windows = FakeTabStore(), window = UUID(), active = Tab()
        let site = try #require(AddressInput.destination("shore.example"))
        var tide = Tab(address: site, state: .asleep, inactiveSince: .distantPast)
        let twin = Tab(address: site, state: .asleep, inactiveSince: .distantPast)
        func archive(_ sleeping: [Tab]) async throws -> Int {
            try await windows.save(TabSession(tabs: [active] + sleeping, selection: active.id), for: window)
            let tabs = TabsModel(store: windows) { _ in FakeTabPage() }
            defer { tabs.shutdown() }
            await tabs.restore(window)
            await access.archive(from: tabs, days: 30)
            #expect(!tabs.archiveFailed && tabs.session.tabs.map(\.id) == [active.id])
            return try await store.search("", in: .archive, space: space, limit: 100).count
        }
        #expect(try await archive([tide]) == 1)
        #expect(try await archive([tide]) == 1)
        // Another tab with the same page, or one that was used again, is a new entry beside the known one.
        #expect(try await archive([tide, twin]) == 2)
        tide.inactiveSince = Date(timeIntervalSinceReferenceDate: 1)
        #expect(try await archive([tide]) == 3)
    }

    @Test func `A stale edit cannot recreate a deleted bookmark or erase a new title`() async throws {
        let space = UUID()
        let store = LocalStorage(temporary: true, initialSpace: space)
        let item = LibraryEntry(address: "https://birds.example/", title: "Swifts")
        var changed = item
        changed.folder = "Wetlands"
        changed.title = "Herons"
        try await store.append([item], to: .bookmarks, in: space)
        try await store.revise(item, to: changed, space: space)
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.revise(item, to: nil, space: space) }
        #expect(try await store.search("wetlands", in: .bookmarks, space: space) == [changed])
        try await store.revise(changed, to: nil, space: space)
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.revise(changed, to: item, space: space) }
        await #expect(throws: LocalStorage.Failure.privateSession) { try await store.revise(item, to: nil, space: nil) }
        #expect(try await store.search("", in: .bookmarks, space: space).isEmpty)
    }

    @Test func `Invalid bookmark destinations and folder controls cannot be indexed`() {
        let bad = LibraryEntry(address: "file:///tmp/blocked", title: "Local")
        let spoof = LibraryEntry(address: "https://birds.example/", title: "Page", folder: "Notes\u{202e}evil")
        #expect(throws: LocalStorage.Failure.invalid) { try bad.validate() }
        #expect(throws: LocalStorage.Failure.invalid) { try spoof.validate() }
    }

    @MainActor @Test func `Website groups match domain boundaries and require explicit selection`() async throws {
        #expect(WebsiteRemoval.matches(host: "docs.birds.example", domain: "birds.example"))
        #expect(!WebsiteRemoval.matches(host: "notbirds.example", domain: "birds.example"))
        #expect(!WebsiteRemoval.matches(host: "birds.example", domain: "example"))
        #expect(!WebsiteRemoval.matches(host: "127.0.0.1", domain: "0.1"))
        let store = FakeLibraryStore()
        let space = UUID()
        var clears = 0
        let model = LibraryBrowser(store: store, space: space)
        let site = try #require(AddressInput.destination("birds.example"))
        let selected = WebsiteRemoval(domain: "birds.example") { clears += 1 }
        try await model.apply(.erase(site, .distantPast), value: nil, group: nil)
        try await model.apply(.erase(nil, .distantPast), value: nil, group: selected)
        #expect(clears == 0)
        try await model.apply(.erase(site, .distantPast), value: nil, group: selected)
        #expect(clears == 1)
    }

    @MainActor @Test func `Deleting visits tells the window and other changes do not`() async throws {
        let store = FakeLibraryStore()
        let space = UUID()
        let entry = LibraryEntry(address: "https://shore.example/", title: "Tides")
        for place in [LibraryCollection.history, .bookmarks, .archive] {
            try await store.append([entry], to: place, in: space)
        }
        let model = LibraryBrowser(store: store, space: space)
        var told = 0
        model.visitsDeleted = { told += 1 }
        model.collection = .bookmarks
        try await model.apply(.forget(entry), value: nil, group: nil)
        #expect(told == 0)
        model.collection = .history
        try await model.apply(.visit(entry), value: nil, group: nil)
        #expect(told == 1)
        try await model.apply(.erase(nil, .distantPast), value: nil, group: nil)
        #expect(told == 2)
    }

    @MainActor @Test func `Paging and filtering restart from the newest matching visit`() async throws {
        let store = FakeLibraryStore()
        let space = UUID()
        let entries = (0..<43).map { LibraryEntry(address: "https://birds.example/", title: "Page \($0)") }
        try await store.append(entries, to: .history, in: space)
        let model = LibraryBrowser(store: store, space: space)
        await model.load()
        #expect(model.more && model.items.count == 40)
        model.turn(forward: true)
        await model.load()
        #expect(model.items == Array(entries.prefix(3).reversed()))
        model.search = "Page 41"
        await model.load()
        #expect(model.isFirst && model.items == [entries[41]])
        try await model.apply(.visit(entries[41]), value: nil, group: nil)
        await model.load()
        #expect(model.items.isEmpty)
        #expect(await store.search("", in: .history, space: space, limit: 100).count == 42)
    }

    @Test func `A compact text block splits safely when a picture arrives`() async throws {
        let space = UUID()
        let store = LocalStorage(temporary: true, initialSpace: space)
        let entries = (0..<500).map { LibraryEntry(address: "https://example.com/", title: "Bird \($0)") }
        #expect(LibraryBlock.packingCount(entries[...]) == 500)
        try await store.append(entries, to: .history, in: space)
        let photo = LibraryEntry(address: "https://example.com/", title: "Nest", picture: Data([1, 2, 3]))
        #expect(LibraryBlock.packingCount((entries + [photo])[...]) == 256)
        try await store.append([photo], to: .history, in: space)
        #expect(try await store.search("", in: .history, space: space, limit: 2) == [photo, entries[499]])
        #expect(try await store.search("Bird 0", in: .history, space: space) == [entries[0]])
        await #expect(throws: LocalStorage.Failure.invalid) {
            try await store.append([entries[255]], to: .history, in: space)
        }
    }

    @MainActor @Test func `Only ordinary completed visits queue for the correct owner`() async throws {
        let store = FakeLibraryStore()
        let id = UUID()
        #expect(LibraryModel(space: nil, store: store) == nil)
        let recorder = try #require(LibraryModel(space: id, store: store))
        let address = try #require(AddressInput.destination("https://example.com/page?key=sensitive#session"))
        recorder.record(address, title: "A title")
        recorder.record(address, title: "Line\nTwo")
        recorder.record(address, title: String(repeating: "é", count: 513))
        recorder.record(address, title: "Hidden\u{202e}control")
        recorder.record(address, title: nil)
        let insecure = try #require(URL(string: "http://example.com/"))
        let plain = try #require(WebAddress(insecure))
        recorder.record(plain, title: "Plain")
        await recorder.flush()
        let visits = await store.search("", in: .history, space: id, limit: 10)
        #expect(visits.map(\.title) == Array(repeating: "example.com", count: 4) + ["A title"])
        #expect(visits.allSatisfy { $0.address == "https://example.com/page" && $0.picture == nil })
        #expect(await store.search("", in: .history, space: UUID(), limit: 10).isEmpty)
        #expect(!recorder.missedVisit)
    }

    @MainActor @Test func `Quit drains every pending visit before the database reopens`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Ordinary.store")
        let space = UUID()
        let store = LocalStorage(location: file, initialSpace: space)
        let recorder = try #require(LibraryModel(space: space, store: store))
        let address = try #require(AddressInput.destination("example.com/page"))
        for index in 0..<20 { recorder.record(address, title: "Record \(index)") }
        await recorder.flush()
        let reader = LocalStorage(location: file)
        let titles = try await reader.search("", in: .history, space: space).map(\.title)
        #expect(titles == (0..<20).reversed().map { "Record \($0)" })
        #expect(!recorder.missedVisit)
        let missing = try #require(LibraryModel(space: UUID(), store: store))
        missing.record(address, title: "Discard")
        await missing.flush()
        #expect(missing.missedVisit)
        #expect(try await reader.search("Discard", in: .history, space: space).isEmpty)
    }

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
        _ = try await store.exportBackup(windows: .windows([]))
    }

    @Test func `An oversized index is rejected before a miss`() throws {
        let entry = LibraryEntry(address: "https://example.com/", title: "Page")
        let block = try LibraryBlock(space: UUID(), collection: .history, position: 1, entries: [entry])
        block.index = Data(repeating: 1, count: 4 * 1024 * 1024 + 1)
        let key = try FakeStorageKeys().create()
        try block.protect(using: key)
        #expect(throws: LocalStorage.Failure.invalid) { try block.mayContain(Data("missing".utf8), using: key) }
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
        let ordered = times.sorted()
        Attachment.record(
            "Samples \(times), median \(ordered[3]), range \(ordered[0]) to \(ordered[6])",
            named: "One hundred thousand encrypted visits")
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
        _ = try await store.exportBackup(windows: .windows([]))
    }

    /// Counting matches from the newest one showed a visit twice when another window added one, and skipped one after a
    /// deletion.
    @Test(arguments: [false, true])
    func `The next page continues after the last visit shown, whatever changed meanwhile`(real: Bool) async throws {
        let space = UUID()
        let store: any LibraryStore = real ? LocalStorage(temporary: true, initialSpace: space) : FakeLibraryStore()
        func visits(_ range: Range<Int>) -> [LibraryEntry] {
            range.map { LibraryEntry(address: "https://birds.example/\($0)", title: "Page \($0)") }
        }
        let old = visits(0..<600)
        try await store.append(old, to: .history, in: space)
        let newest = Array(old.reversed())
        let first = try await store.page("", in: .history, space: space, after: nil, limit: 40)
        #expect(first.entries == Array(newest[..<40]))
        try await store.append(visits(600..<603), to: .history, in: space)
        try await store.deleteVisit(newest[5], space: space)
        let second = try await store.page("", in: .history, space: space, after: first.next, limit: 40)
        #expect(second.entries == Array(newest[40..<80]))
        // The entry that names the place can be the deleted one.
        try await store.deleteVisit(newest[79], space: space)
        let third = try await store.page("", in: .history, space: space, after: second.next, limit: 40)
        #expect(third.entries == Array(newest[80..<120]))
        // A visit with a picture splits the newest group.
        var picture = LibraryEntry(address: "https://birds.example/picture", title: "Picture")
        picture.picture = Data(repeating: 1, count: 64)
        try await store.append([picture], to: .history, in: space)
        var seen = third.entries, next = third.next
        while let place = next {
            let page = try await store.page("", in: .history, space: space, after: place, limit: 100)
            seen += page.entries
            next = page.next
        }
        #expect(seen == Array(newest[80...]))
        let found = try await store.page("Page 59", in: .history, space: space, after: nil, limit: 10)
        // Page 59 and 590 to 599 without the deleted 594. A page that is exactly full doesn’t promise another one.
        #expect(found.entries.count == 10 && found.next == nil)
    }

    @Test func `One space is read without opening the others`() async throws {
        let first = UUID(), second = UUID()
        let store = LocalStorage(temporary: true, initialSpace: first)
        try await store.saveSpace(SpaceDetails(id: second, name: "Work", position: 1))
        #expect(try await store.space(second).name == "Work")
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.space(UUID()) }
    }

    @Test func `A malformed block cannot supply a search result`() throws {
        let invalid = LibraryEntry(address: "file:///sample", title: "Fake")
        let block = try LibraryBlock(space: UUID(), collection: .history, position: 1, entries: [invalid])
        let key = try FakeStorageKeys().create()
        #expect(throws: LocalStorage.Failure.invalid) { try block.entries(using: key) }
        try block.protect(using: key)
        #expect(throws: LocalStorage.Failure.invalid) { try block.entries(using: key) }
    }
}

extension LocalStorage {
    fileprivate func seedBlocks(space: UUID, first: LibraryEntry, latest: LibraryEntry) throws {
        let key = try cipher()
        let context = try context()
        let older = try LibraryBlock(space: space, collection: .history, position: 1, entries: [first])
        older.identities = try JSONEncoder().encode([first.id.uuidString.lowercased()])
        try older.protect(using: key)
        context.insert(older)
        let newer = try LibraryBlock(space: space, collection: .history, position: 2, entries: [latest])
        try newer.protect(using: key)
        context.insert(newer)
        try context.save()
    }
}
