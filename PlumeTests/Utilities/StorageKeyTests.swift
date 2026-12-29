import CryptoKit
import Foundation
import SwiftData
import Security
import Testing

@testable import Plume

/// Checks Keychain access with a disposable identifier and made-up bytes.
struct StorageKeyTests {
    @Test func `Location permissions cannot be opened as link rules or receipts`() throws {
        let key = try StorageCipher(account: UUID(), key: SymmetricKey(size: .bits256))
        let id = UUID().uuidString
        let bytes = try key.seal(Data("fixture".utf8), for: "location." + id)
        for purpose in ["downloads." + id, "location." + UUID().uuidString, "external.routes.v1", "backup.2"] {
            #expect(throws: LocalStorage.Failure.invalid) { try key.open(bytes, for: purpose, limit: 1024) }
        }
    }

    @Test func `All sources must supply a 256 bit local key`() throws {
        for size in [SymmetricKeySize.bits128, .bits192] {
            #expect(throws: LocalStorage.Failure.keyUnavailable) {
                try StorageCipher(account: UUID(), key: SymmetricKey(size: size))
            }
        }
        let cipher = try StorageCipher(account: UUID(), key: SymmetricKey(size: .bits256))
        let value = Data("sample".utf8)
        let first = try cipher.seal(value, for: "test")
        let second = try cipher.seal(value, for: "test")
        #expect(first != second)
        #expect(try cipher.open(first, for: "test", limit: value.count) == value)
        var changed = first
        changed[changed.startIndex] ^= 1
        #expect(throws: LocalStorage.Failure.invalid) {
            try cipher.open(changed, for: "test", limit: value.count)
        }
    }

    @Test @concurrent func `A disposable Mac Keychain item survives reopening and is never recreated on read`()
        async throws
    {
        let service = "Plume synthetic storage " + UUID().uuidString
        let keys = MacStorageKeys(service: service)
        let created = try keys.create()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: created.account.uuidString,
        ]
        do {
            defer { #expect(SecItemDelete(query as CFDictionary) == errSecSuccess) }
            let bytes = Data("synthetic".utf8)
            let sealed = try created.seal(bytes, for: "check")
            let reopened = try MacStorageKeys(service: service).existing(created.account)
            #expect(try reopened.open(sealed, for: "check", limit: bytes.count) == bytes)
        }
        #expect(throws: LocalStorage.Failure.keyUnavailable) { try keys.existing(created.account) }
    }

    private nonisolated struct WrongKeys: StorageKeys {
        func create() throws -> StorageCipher { throw LocalStorage.Failure.keyUnavailable }

        func existing(_ account: UUID) throws -> StorageCipher {
            try StorageCipher(account: account, key: SymmetricKey(size: .bits256))
        }
    }

    @Test func `The database journal tab copy and backup contain no readable visit`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Library.store")
        let space = UUID()
        let store = LocalStorage(location: file, initialSpace: space)
        let picture = Data("HeronsAboveTheWater".utf8)
        let address = try #require(URL(string: "https://example.com/BlueRiverCanoe"))
        let entry = LibraryEntry(address: address.absoluteString, title: "GoldenEstuary", picture: picture)
        let checked = try #require(WebAddress(address))
        let tab = Tab(address: checked)
        let session = TabSession(tabs: [tab], selection: tab.id)
        let window = UUID()
        try await store.save(session, for: window)
        try await store.append([entry], to: .history, in: space)
        let backup = try await store.exportBackup(windows: .windows([window]), initial: space)
        #if os(macOS)
            try BackupCommand.write(backup, to: root.appending(path: "Plume.backup"))
        #else
            try backup.write(to: root.appending(path: "Plume.backup"))
        #endif
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        #expect(files.contains(file))
        #expect(files.contains { $0.lastPathComponent.hasSuffix("-wal") })
        for url in files {
            let contents = try Data(contentsOf: url)
            for text in [
                "BlueRiverCanoe", "bluerivercanoe", entry.title, entry.title.lowercased(),
                picture.base64EncodedString(),
            ] {
                #expect(contents.range(of: Data(text.utf8)) == nil)
            }
            #expect(contents.range(of: picture) == nil)
        }
        let wrong = LocalStorage(location: file, keys: WrongKeys())
        await #expect(throws: LocalStorage.Failure.invalid) { try await wrong.load(window) }
        await #expect(throws: LocalStorage.Failure.invalid) { try await wrong.save(.initial, for: window) }
        await #expect(throws: LocalStorage.Failure.invalid) { try await wrong.append([entry], to: .history, in: space) }
        let reader = LocalStorage(location: file)
        #expect(try await reader.search("estuary", in: .history, space: space) == [entry])
        #expect(try await reader.load(window) == session)
        let target = LocalStorage(temporary: true)
        var corrupt = backup
        corrupt[corrupt.count - 1] ^= 1
        await #expect(throws: LocalStorage.Failure.invalid) { try await target.restoreBackup(corrupt) }
        #expect(throws: LocalStorage.Failure.invalid) { try LocalBackup.open(backup, using: WrongKeys()) }
        #expect(try await target.spaces().isEmpty)
        let result = try await target.restoreBackup(backup)
        #expect(try await target.search("", in: .history, space: result.initial) == [entry])
        #expect(try await target.load(window) == session)
    }

    @Test func `Ciphertext belongs to one field collection position and space`() throws {
        let entry = LibraryEntry(address: "https://example.com/", title: "Estuary")
        let key = try FakeStorageKeys().create()
        let space = UUID()
        let block = try LibraryBlock(space: space, collection: .history, position: 1, entries: [entry])
        try block.protect(using: key)
        let original = block.index
        #expect(try block.entries(using: key) == [entry])
        #expect(try block.mayContain(Data("estuary".utf8), using: key))
        block.index = block.payload
        #expect(throws: LocalStorage.Failure.invalid) { try block.mayContain(Data(), using: key) }
        block.index = original
        block.space = UUID()
        #expect(throws: LocalStorage.Failure.invalid) { try block.entries(using: key) }
        block.space = space
        block.position = 2
        #expect(throws: LocalStorage.Failure.invalid) { try block.ids(using: key) }
        block.position = 1
        block.kind = LibraryCollection.bookmarks.rawValue
        #expect(throws: LocalStorage.Failure.invalid) { try block.entries(using: key) }
        block.kind = LibraryCollection.history.rawValue
        block.index[0] ^= 1
        #expect(throws: LocalStorage.Failure.invalid) { try block.mayContain(Data(), using: key) }
    }

    @Test func `A legacy profile cannot mint permission for cleartext visits`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Earlier.store")
        var untrusted = SpaceDetails(id: UUID(), name: "Lake", position: 0)
        untrusted.httpSites = ["birds.example:80"]
        do {
            let schema = Schema(versionedSchema: LocalSchema.self)
            let config = ModelConfiguration("Tabs", schema: schema, url: url, cloudKitDatabase: .none)
            let database = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(database)
            context.insert(try SpaceArchive(untrusted))
            try context.save()
        }
        for _ in 0..<2 {
            let reader = LocalStorage(location: url, keys: FakeStorageKeys())
            await #expect(throws: SwiftDataError.self) { try await reader.spaces() }
        }
    }

    @Test func `An unprotected index is refused before key lookup and left intact`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Earlier.store")
        let space = UUID()
        let entry = LibraryEntry(address: "https://example.com/", title: "Marsh")
        do {
            let schema = Schema(versionedSchema: LocalSchema.self)
            let config = ModelConfiguration("Tabs", schema: schema, url: url, cloudKitDatabase: .none)
            let database = try ModelContainer(for: schema, configurations: [config])
            let context = ModelContext(database)
            let block = try LibraryBlock(space: space, collection: .history, position: 1, entries: [entry])
            block.index = Data()
            context.insert(block)
            context.insert(try SpaceArchive(SpaceDetails(id: space, name: "Lake", position: 0)))
            try context.save()
        }
        for reader in [LocalStorage(location: url, keys: WrongKeys()), LocalStorage(location: url)] {
            await #expect(throws: SwiftDataError.self) {
                try await reader.search("marsh", in: .history, space: space)
            }
        }
        let schema = Schema(versionedSchema: LocalSchema.self)
        let config = ModelConfiguration("Tabs", schema: schema, url: url, cloudKitDatabase: .none)
        let database = try ModelContainer(for: schema, configurations: [config])
        let context = ModelContext(database)
        let blocks = try context.fetch(FetchDescriptor<LibraryBlock>())
        try #require(blocks.count == 1)
        #expect(blocks[0].index.isEmpty)
        #expect(try JSONDecoder().decode([LibraryEntry].self, from: blocks[0].payload) == [entry])
    }
}
