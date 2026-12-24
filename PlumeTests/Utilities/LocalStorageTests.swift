import Foundation
import SwiftData
import Testing

@testable import Plume

/// Exercises migration and local exchange using fresh temporary stores.
struct LocalStorageTests {
    @MainActor @Test func `The first registration read cannot acknowledge an import early`() async {
        let first = await BrowserLaunch.recover { await Task.yield() }
        #expect(first == .pending)
        let failed = await BrowserLaunch.recover { throw LocalStorage.Failure.invalid }
        #expect(failed == .unavailable)
    }

    private func directory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test(arguments: [false, true])
    func `Interrupted restore registers the same profile and windows on restart`(partial: Bool) async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = UUID().uuidString
        let initial = UUID().uuidString
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: registry)
            defaults.removeObject(forKey: initial)
        }
        let source = UUID()
        let window = UUID()
        let original = LocalStorage(temporary: true, initialSpace: source)
        let session = TabSession.initial
        try await original.save(session, for: window)
        let data = try await original.exportBackup(windows: [window], initial: source)
        let file = root.appending(path: "Restore.store")
        let result = try await LocalStorage(location: file).restoreBackup(data)
        let profile = try #require(result.initial)
        if partial { defaults.set(profile.uuidString, forKey: initial) }
        let next = LocalStorage(location: file)
        let recovered = try await BackupCommand.recover(database: next, registry: registry, initial: initial)
        #expect(recovered)
        #expect(defaults.string(forKey: initial) == profile.uuidString)
        #expect(defaults.stringArray(forKey: registry) == [window.uuidString])
        #expect(try await next.load(window) == session)
        defaults.set([String](), forKey: registry)
        let repeated = try await BackupCommand.recover(database: next, registry: registry, initial: initial)
        #expect(!repeated)
        #expect(defaults.stringArray(forKey: registry) == [])
        let pending = try await next.registration()
        #expect(pending == nil)
    }

    @Test func `Restore requires an absent registry even when an existing list is empty`() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = UUID().uuidString
        let initial = UUID().uuidString
        let defaults = UserDefaults.standard
        defer {
            defaults.removeObject(forKey: registry)
            defaults.removeObject(forKey: initial)
        }
        let source = UUID()
        let window = UUID()
        let session = TabSession.initial
        let original = LocalStorage(temporary: true, initialSpace: source)
        try await original.save(session, for: window)
        defaults.set(source.uuidString, forKey: initial)
        let deleted = try #require(UUID(uuidString: "ABCDEFAB-1234-4567-89AB-123456ABCDEF"))
        try await original.save(.initial, for: deleted)
        defaults.set(
            [
                deleted.uuidString, window.uuidString, "-" + deleted.uuidString.lowercased(),
                window.uuidString.lowercased(),
            ],
            forKey: registry)
        try await BackupCommand.run(
            restore: false, database: original, directory: root, registry: registry, initial: initial)
        defaults.removeObject(forKey: initial)
        defaults.set([String](), forKey: registry)
        let target = LocalStorage(location: root.appending(path: "Empty.store"))
        await #expect(throws: LocalStorage.Failure.occupied) {
            try await BackupCommand.run(
                restore: true, database: target, directory: root, registry: registry, initial: initial)
        }
        #expect(try await target.spaces().isEmpty)
        #expect(try await target.load(window) == nil)
        #expect(defaults.stringArray(forKey: registry) == [])
        defaults.removeObject(forKey: registry)
        try await BackupCommand.run(
            restore: true, database: target, directory: root, registry: registry, initial: initial)
        #expect(try await target.load(window) == session)
        #expect(try await target.load(deleted) == nil)
        #expect(defaults.stringArray(forKey: registry) == [window.uuidString])
        let profile = try #require(defaults.string(forKey: initial))
        #expect(profile != source.uuidString)
    }

    @Test func `Only one backup command works at a time`() throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try BackupCommand.claim(in: root)
        #expect(throws: LocalStorage.Failure.occupied) { try BackupCommand.claim(in: root) }
        try first.close()
        try BackupCommand.claim(in: root).close()
        // A link in its place must not make Plume open another file.
        let lock = root.appending(path: "Plume.backup.lock")
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createSymbolicLink(at: lock, withDestinationURL: root.appending(path: "other"))
        #expect(throws: LocalStorage.Failure.occupied) { try BackupCommand.claim(in: root) }
    }

    private func legacy(_ url: URL, window: UUID, session: TabSession) throws {
        let config = ModelConfiguration("Tabs", url: url, cloudKitDatabase: .none)
        let database = try ModelContainer(for: TabArchive.self, configurations: config)
        let context = ModelContext(database)
        context.insert(TabArchive(window: window, payload: try JSONEncoder().encode(SavedTabs(session))))
        try context.save()
    }

    @Test func `Unprotected tabs stay unmodified across repeated refusals`() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Tabs.store")
        let window = UUID()
        let original = TabSession.initial
        try legacy(url, window: window, session: original)
        for _ in 0..<2 {
            let store = LocalStorage(location: url, initialSpace: UUID())
            await #expect(throws: SwiftDataError.self) { try await store.load(window) }
        }
        let config = ModelConfiguration("Tabs", url: url, cloudKitDatabase: .none)
        let database = try ModelContainer(for: TabArchive.self, configurations: config)
        let context = ModelContext(database)
        let rows = try context.fetch(FetchDescriptor<TabArchive>())
        try #require(rows.count == 1)
        #expect(rows.first?.window == window)
        #expect(try SavedTabs.restore(rows[0].payload) == original)
    }

    @Test func `A space keeps local HTTP exceptions but a backup cannot grant them`() async throws {
        let space = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        let store = LocalStorage(temporary: true, initialSpace: space.id)
        try await store.saveSpace(space)
        try await store.updateAutoplay(["play.example"], in: space.id)
        try await store.updateHTTP(["birds.example:80"], in: space.id)
        try await store.updateScripts(["other.example"], in: space.id)
        let current = try await store.spaces()
        #expect(current.first?.httpSites == ["birds.example:80"])
        let data = try await store.exportBackup(windows: [], initial: space.id)
        let copy = try JSONDecoder().decode(LocalBackup.self, from: LocalBackup.open(data, using: FakeStorageKeys()))
        #expect(copy.spaces.first?.httpSites.isEmpty == true)
        #expect(copy.spaces.first?.autoplaySites.isEmpty == true)
        var modified = space
        modified.autoplaySites = ["play.example"]
        let unsafeCopy = LocalBackup(spaces: [modified], windows: [], groups: [])
        #expect(throws: LocalStorage.Failure.invalid) { try unsafeCopy.validate() }
        #expect(copy.spaces.first?.blockedScripts == ["other.example"])
        let injected = LocalBackup(spaces: current, windows: [], groups: [])
        #expect(throws: LocalStorage.Failure.invalid) { try injected.validate() }
    }

    @Test func `A fresh database restores windows and library without reviving deleted pictures`() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Tabs.store")
        let file = root.appending(path: "Plume.backup")
        let space = SpaceDetails(id: UUID(), name: "Reading", position: 0, blockedScripts: ["example.com"])
        let hidden = Data("unique synthetic picture".utf8)
        let visit = LibraryEntry(address: "https://example.com/page", title: "Sample", picture: hidden)
        let bookmark = LibraryEntry(address: "https://example.com/saved", title: "Saved")
        let window = UUID()
        let session = TabSession.initial
        do {
            let store = LocalStorage(location: url)
            try await store.saveSpace(space)
            try await store.save(session, for: window)
            try await store.append([visit], to: .history, in: space.id)
            try await store.append([bookmark], to: .bookmarks, in: space.id)
            let original = try await store.exportBackup(windows: [window], initial: space.id)
            let remapped = try BackupCommand.freshProfiles(from: LocalBackup.open(original, using: FakeStorageKeys()))
            let newID = try #require(remapped.initial)
            #expect(newID != space.id)
            #expect(remapped.spaces.first?.id == newID)
            #expect(remapped.groups.allSatisfy { $0.space == newID })
            #expect(remapped.spaces.first?.blockedScripts == space.blockedScripts)
            try BackupCommand.write(original, to: file)
            #expect(throws: (any Error).self) { try BackupCommand.write(Data([0]), to: file) }
            #expect(try BackupCommand.read(file) == original)
            let link = root.appending(path: "link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            #expect(throws: LocalStorage.Failure.invalid) { try BackupCommand.read(link) }
            try await store.eraseHistory(in: space.id)
        }
        let reopened = LocalStorage(location: url)
        #expect(try await reopened.search("", in: .history, space: space.id).isEmpty)
        let cleaned = try await reopened.exportBackup(windows: [window])
        let contents = try LocalBackup.open(cleaned, using: FakeStorageKeys())
        #expect(contents.range(of: Data(hidden.base64EncodedString().utf8)) == nil)
        #expect(cleaned.range(of: Data(hidden.base64EncodedString().utf8)) == nil)
        let restored = LocalStorage(temporary: true)
        let data = try BackupCommand.read(file)
        let result = try await restored.restoreBackup(data)
        #expect(result.windows == [window])
        let profile = try #require(result.initial)
        #expect(profile != space.id)
        let expected = SpaceDetails(
            id: profile, name: space.name, position: space.position, blockedScripts: space.blockedScripts)
        #expect(try await restored.spaces() == [expected])
        #expect(try await restored.search("", in: .history, space: space.id).isEmpty)
        #expect(try await restored.load(window) == session)
        #expect(try await restored.search("", in: .history, space: profile) == [visit])
        #expect(try await restored.search("", in: .bookmarks, space: profile) == [bookmark])
        await #expect(throws: LocalStorage.Failure.occupied) { try await restored.restoreBackup(cleaned) }
        #expect(try await restored.search("", in: .history, space: profile) == [visit])
    }

    @Test func `Restore refuses plaintext in both backup versions`() async throws {
        let store = LocalStorage(temporary: true)
        let space = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        let other = SpaceDetails(id: UUID(), name: "Work", position: 1)
        let legacy = LocalBackup(spaces: [space], windows: [], groups: [])
        let json = try JSONEncoder().encode(legacy)
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.restoreBackup(json) }
        let window = LocalBackup.Window(
            id: UUID(), tabs: try JSONEncoder().encode(SavedTabs(.initial)), owner: other.id)
        let current = LocalBackup(
            initial: space.id, version: 2, spaces: [space, other], windows: [window], groups: [])
        try current.validate()
        let plaintext = try JSONEncoder().encode(current)
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.restoreBackup(plaintext) }
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.restoreBackup(json) }
        #expect(try await store.spaces().isEmpty)
        let sealed = try LocalBackup.seal(json, using: FakeStorageKeys().create())
        let imported = try await store.restoreBackup(sealed)
        let newProfile = try #require(imported.initial)
        #expect(newProfile != space.id)
        #expect(try await store.spaces().map(\.id) == [newProfile])
    }

    @Test func `Unsafe imports leave the entire destination empty`() async throws {
        let store = LocalStorage(temporary: true)
        let space = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        let item = LibraryEntry(address: "file:///sample", title: "Sample")
        var backup = LocalBackup(
            spaces: [space], windows: [], groups: [.init(space: space.id, collection: .history, entries: [item])])
        for _ in 0..<2 {
            let data = try JSONEncoder().encode(backup)
            await #expect(throws: LocalStorage.Failure.invalid) { try await store.restoreBackup(data) }
            let sealed = try LocalBackup.seal(data, using: FakeStorageKeys().create())
            await #expect(throws: LocalStorage.Failure.invalid) { try await store.restoreBackup(sealed) }
            backup.groups = []
            backup.version = 99
        }
        #expect(try await store.spaces().isEmpty)
    }

    @Test func `Export refuses an unprotected tab database before first use`() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Tabs.store")
        let window = UUID()
        try legacy(file, window: window, session: .initial)
        let store = LocalStorage(location: file)
        await #expect(throws: SwiftDataError.self) {
            try await store.exportBackup(windows: [window], initial: UUID())
        }
        #expect(FileManager.default.fileExists(atPath: file.path()))
    }
}
