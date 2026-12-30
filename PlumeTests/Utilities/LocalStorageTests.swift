import CryptoKit
import Foundation
import SwiftData
import Testing

@testable import Plume

/// Exercises migration and local exchange using fresh temporary stores.
struct LocalStorageTests {
    #if os(macOS)
        @MainActor @Test func `The first registration read cannot acknowledge an import early`() async {
            let first = await BrowserLaunch.recover { await Task.yield() }
            #expect(first == .pending)
            let failed = await BrowserLaunch.recover { throw LocalStorage.Failure.invalid }
            #expect(failed == .unavailable)
        }
    #endif

    private func directory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    #if os(macOS)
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
            let data = try await original.exportBackup(windows: .windows([window]), initial: source)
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
    #endif

    #if os(macOS)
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
    #endif

    #if os(macOS)
        @Test func `Only one backup command works at a time`() throws {
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let first = try BackupCommand.claim(in: root)
            #expect(throws: LocalStorage.Failure.occupied) { try BackupCommand.claim(in: root) }
            try first.close()
            try BackupCommand.claim(in: root).close()
            // Open browsers share the lock, and neither side starts beside the other.
            let browser = try BackupCommand.claim(in: root, browsing: true)
            let other = try BackupCommand.claim(in: root, browsing: true)
            #expect(throws: LocalStorage.Failure.occupied) { try BackupCommand.claim(in: root) }
            try browser.close()
            try other.close()
            // A link in its place must not make Plume open another file.
            let lock = root.appending(path: "Plume.backup.lock")
            try FileManager.default.removeItem(at: lock)
            try FileManager.default.createSymbolicLink(at: lock, withDestinationURL: root.appending(path: "other"))
            #expect(throws: LocalStorage.Failure.invalid) { try BackupCommand.claim(in: root) }
        }

        @Test func `The browser waits for a running backup command and then keeps others out`() async throws {
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let command = try BackupCommand.claim(in: root)
            await #expect(throws: LocalStorage.Failure.occupied) {
                try await BackupCommand.enter(in: root, waiting: .milliseconds(150))
            }
            async let entered = BackupCommand.enter(in: root)
            try await Task.sleep(for: .milliseconds(150))
            try command.close()
            let browser = try await entered
            #expect(throws: LocalStorage.Failure.occupied) { try BackupCommand.claim(in: root) }
            try browser.close()
        }

        /// A backup that leaves something out must not look complete.
        @Test(arguments: [nil, [String](), ["damaged"], 7] as [(any Sendable)?])
        func `An export finds windows whose list is gone, in every space`(value: (any Sendable)?) async throws {
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let registry = UUID().uuidString, initial = UUID().uuidString, defaults = UserDefaults.standard
            let first = UUID(), second = UUID(), own = UUID(), other = UUID(), closed = UUID()
            let list = "spaceWindows." + second.uuidString
            defer { for key in [registry, initial, list] { defaults.removeObject(forKey: key) } }
            let store = LocalStorage(temporary: true, initialSpace: first)
            try await store.saveSpace(SpaceDetails(id: second, name: "Work", position: 1))
            let page = Tab(address: AddressInput.destination("secret.example"))
            let pin = Tab(address: AddressInput.destination("birds.example"), pinned: true, state: .closed)
            let session = TabSession(tabs: [pin, page], selection: page.id)
            try await store.save(session, for: own)
            try await store.save(session, for: closed)
            try await store.writeWindow(session, window: other, owner: second)
            defaults.set(first.uuidString, forKey: initial)
            for key in [registry, list] { defaults.set(value, forKey: key) }
            func export() async throws -> (missed: Int, windows: [UUID: TabSession]) {
                let folder = root.appending(path: UUID().uuidString)
                let missed = try await BackupCommand.run(
                    restore: false, database: store, directory: folder, registry: registry, initial: initial)
                let bytes = try BackupCommand.read(folder.appending(path: "Plume.backup"))
                let copy = try JSONDecoder().decode(
                    LocalBackup.self, from: LocalBackup.open(bytes, using: FakeStorageKeys()))
                return (
                    missed,
                    try Dictionary(uniqueKeysWithValues: copy.windows.map { ($0.id, try SavedTabs.restore($0.tabs)) })
                )
            }
            let lost = try await export()
            #expect(lost.missed == 0 && Set(lost.windows.keys) == [own, closed, other])

            // A complete list decides, and a window that only keeps its pins never exports a closed tab.
            defaults.set(
                [own.uuidString, WindowRegistry.marker(pinsOnly: own), WindowRegistry.shared], forKey: registry)
            defaults.set([other.uuidString, WindowRegistry.shared], forKey: list)
            let known = try await export()
            #expect(known.missed == 1 && Set(known.windows.keys) == [own, other])
            #expect(known.windows[own]?.tabs.map(\.id) == [pin.id])
        }
    #endif

    /// A new first space would take over the windows of the earlier one.
    @Test func `Lost preferences lead back to the first space instead of a new one`() async throws {
        let key = UUID().uuidString, defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: key) }
        let empty = LocalStorage(temporary: true)
        #expect(try await empty.primarySpace(saved: nil) == nil)
        for name in ["Personal", "Home"] {
            try DecisionReceipt.remove("primary.space")
            let first = UUID(), second = UUID()
            let store = LocalStorage(temporary: true, initialSpace: first)
            try await store.saveSpace(SpaceDetails(id: first, name: name, position: 1, blockedScripts: ["example.com"]))
            // The only space there is must be the first one, even without a receipt.
            for value in [nil, "damaged", UUID().uuidString] {
                try DecisionReceipt.remove("primary.space")
                defaults.set(value, forKey: key)
                try await WindowSessions.confirmSpace(in: store, key: key)
                #expect(defaults.string(forKey: key) == first.uuidString)
            }
            try await store.saveSpace(SpaceDetails(id: second, name: "Work", position: 0))
            for value in [nil, "damaged", UUID().uuidString, second.uuidString] {
                defaults.set(value, forKey: key)
                try await WindowSessions.confirmSpace(in: store, key: key)
                #expect(defaults.string(forKey: key) == first.uuidString)
            }
            #expect(try await store.spaces().first { $0.id == first }?.blockedScripts == ["example.com"])
            // Nobody can tell which of two spaces it was, so Plume must not guess.
            try DecisionReceipt.remove("primary.space")
            defaults.removeObject(forKey: key)
            await #expect(throws: LocalStorage.Failure.invalid) {
                try await WindowSessions.confirmSpace(in: store, key: key)
            }
            #expect(defaults.string(forKey: key) == nil)
        }
        try DecisionReceipt.remove("primary.space")
    }

    /// An iPhone’s backup brings its preferences to a new one, but never the key that opens them.
    @Test func `Sealed preferences of another device go, and protective choices keep their safe position`() throws {
        let suite = "foreign-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let foreign = try StorageCipher(account: UUID(), key: .init(size: .bits256))
        let sealed = try foreign.seal(Data("[]".utf8), for: "anything")
        let leaving = [LocalStorage.linkKey, SyncEnvironment.legacyKey]
        let staying = ["protected.switch", "proxy.policy.v1", "appearance"]
        for key in leaving + staying { defaults.set(sealed, forKey: key) }
        #expect(!SealedSwitch(key: "switch", safe: false, defaults: defaults, scope: suite).read())
        // The histories themselves share their receipts with the sync tests that run meanwhile.
        LocalStorage.retireForeignRecords(in: defaults, environments: [])
        #expect(leaving.allSatisfy { defaults.object(forKey: $0) == nil })
        #expect(staying.allSatisfy { defaults.data(forKey: $0) == sealed })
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
        try await store.updateDownloads(["files.example"], in: space.id)
        try await store.updateScripts(["other.example"], in: space.id)
        let current = try await store.spaces()
        #expect(current.first?.httpSites == ["birds.example:80"])
        let data = try await store.exportBackup(windows: .windows([]), initial: space.id)
        let copy = try JSONDecoder().decode(LocalBackup.self, from: LocalBackup.open(data, using: FakeStorageKeys()))
        #expect(copy.spaces.first?.httpSites.isEmpty == true)
        #expect(copy.spaces.first?.autoplaySites.isEmpty == true)
        #expect(current.first?.downloadSites == ["files.example"])
        #expect(copy.spaces.first?.downloadSites.isEmpty == true)
        var modified = space
        modified.autoplaySites = ["play.example"]
        let unsafeCopy = LocalBackup(spaces: [modified], windows: [], groups: [])
        #expect(throws: LocalStorage.Failure.invalid) { try unsafeCopy.validate() }
        var trusting = space
        trusting.downloadSites = ["files.example"]
        let trustingCopy = LocalBackup(spaces: [trusting], windows: [], groups: [])
        #expect(throws: LocalStorage.Failure.invalid) { try trustingCopy.validate() }
        #expect(copy.spaces.first?.blockedScripts == ["other.example"])
        let injected = LocalBackup(spaces: current, windows: [], groups: [])
        #expect(throws: LocalStorage.Failure.invalid) { try injected.validate() }
    }

    #if os(macOS)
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
                let original = try await store.exportBackup(windows: .windows([window]), initial: space.id)
                let remapped = try LocalBackup.freshProfiles(from: LocalBackup.open(original, using: FakeStorageKeys()))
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
            let cleaned = try await reopened.exportBackup(windows: .windows([window]))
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
    #endif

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
            try await store.exportBackup(windows: .windows([window]), initial: UUID())
        }
        #expect(FileManager.default.fileExists(atPath: file.path()))
    }

    // MARK: Updating from the last release

    /// The records of release 20, on disk with each person.
    ///
    /// A changed line needs a migration and its own test.
    @Test func `The database keeps the layout of the last release`() {
        let layout = Schema(versionedSchema: ProtectedSchema.self).entities.map { entity in
            entity.name + ": " + entity.properties.map(\.name).sorted().joined(separator: " ")
        }
        #expect(
            layout.sorted() == [
                "LibraryBlock: identities index kind payload position space", "RestoreRegistration: profile windows",
                "SpaceArchive: id payload", "StorageIdentity: account check", "TabArchive: payload window",
            ])
        #expect(ProtectedSchema.versionIdentifier == Schema.Version(3, 0, 0))
    }

    /// A window exactly as release 20 wrote it, with made-up sites.
    @Test func `Tabs and pins saved by the last release come back unchanged`() async throws {
        let ids = [
            "0B0F6A0E-0000-4000-8000-000000000001", "0B0F6A0E-0000-4000-8000-000000000002",
            "0B0F6A0E-0000-4000-8000-000000000003", "0B0F6A0E-0000-4000-8000-000000000004",
        ]
        let saved = """
            {"selection":"\(ids[2])","entries":[
            {"id":"\(ids[0])","address":"https://birds.example/","pinned":true,"pinTitle":"Birds",
            "customName":"My birds","keepAwake":true,"closed":false,"inactiveSince":700000000},
            {"id":"\(ids[1])","address":"https://nests.example/a?b=1","pinned":true,"keepAwake":false,"closed":true},
            {"id":"\(ids[2])","address":"https://shore.example/tide","pinned":false,"keepAwake":false,"closed":false},
            {"id":"\(ids[3])","pinned":false,"keepAwake":false,"closed":false}]}
            """
        let session = try SavedTabs.restore(Data(saved.utf8))
        #expect(session.tabs.map(\.id.uuidString) == ids && session.selection?.uuidString == ids[2])
        #expect(session.tabs.map(\.state) == [.asleep, .closed, .open, .asleep])
        #expect(session.tabs.map(\.pinned) == [true, true, false, false])
        #expect(session.tabs[0].pinTitle == "Birds" && session.tabs[0].customName == "My birds")
        #expect(session.tabs[0].keepAwake && session.tabs[0].inactiveSince != nil)
        #expect(
            session.tabs.map { $0.address?.url.absoluteString } == [
                "https://birds.example/", "https://nests.example/a?b=1", "https://shore.example/tide", nil,
            ])
        // The new version saves and reads the same window from disk.
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Tabs.store")
        let window = UUID()
        try await LocalStorage(location: file).save(session, for: window)
        #expect(try await LocalStorage(location: file).load(window) == session)
    }
}
