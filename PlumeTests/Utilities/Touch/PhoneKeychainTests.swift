import Foundation
import Testing

@testable import Plume

/// Uses the real keychain of an iPhone or iPad under a name of its own.
@Suite(.serialized) struct PhoneKeychainTests {
    private let service = "Plume synthetic " + UUID().uuidString

    /// Deletes every item of this test’s own service, and nothing else.
    ///
    /// Each test calls it before its first write, so an early end leaves nothing behind.
    private func clean() {
        let status = SecItemDelete(MacKeychain(service: service, guarded: true).query() as CFDictionary)
        #expect(status == errSecSuccess || status == errSecItemNotFound, "The test items are still there: \(status)")
        do {
            #expect(try Keychain(service: service, permanent: true).accounts().isEmpty)
        } catch {
            Issue.record(error, "The test items can't be counted.")
        }
    }

    @Test func `Cleaning up removes only the items of one test`() throws {
        let neighbor = Keychain(service: service + " neighbor", permanent: true)
        defer { #expect(throws: Never.self) { try neighbor.remove("wren") } }
        try neighbor.write(Data([3]), for: "wren")
        for account in ["robin", "finch"] {
            try Keychain(service: service, permanent: true).write(Data([1]), for: account)
        }
        clean()
        #expect(try neighbor.read("wren") == Data([3]))
    }

    @Test func `An item is created, replaced, listed and deleted`() throws {
        let keychain = Keychain(service: service, permanent: true)
        defer { clean() }
        #expect(try keychain.read("robin") == nil)
        #expect(try keychain.accounts().isEmpty)
        try keychain.write(Data([1]), for: "robin")
        try keychain.write(Data([2]), for: "robin")
        #expect(try keychain.read("robin") == Data([2]))
        #expect(try keychain.accounts() == ["robin"])
        // Another start of Plume finds the same item, and nothing moves.
        Keychain.relaunch(service)
        #expect(try Keychain(service: service, permanent: true).read("robin") == Data([2]))
        #expect(try Keychain(service: service + " other").read("robin") == nil)
        try keychain.remove("robin")
        try keychain.remove("robin")
        #expect(try keychain.read("robin") == nil)
    }

    /// A backup or a new device must never receive the key.
    @Test func `Items stay on this device`() throws {
        let fields = MacKeychain(service: service, guarded: true).query("robin")
        #expect(fields[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(fields[kSecUseDataProtectionKeychain as String] as? Bool == true)
        let keychain = Keychain(service: service)
        defer { clean() }
        try keychain.write(Data([1]), for: "robin")
        var query = fields
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        #expect(unsafe SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let access = (result as? [String: Any])?[kSecAttrAccessible as String] as? String
        #expect(access == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }

    /// Files without their key must stay as they are.
    ///
    /// Starting over would lose them without a word.
    @Test func `A lost key never makes an empty database`() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Tabs.store")
        let keys = MacStorageKeys(service: service)
        let window = UUID()
        defer { clean() }
        try await LocalStorage(location: file, keys: keys).save(.initial, for: window)
        let keychain = Keychain(service: service, permanent: true)
        let account = try #require(try keychain.accounts().first)
        let key = try #require(try keychain.read(account))
        try keychain.remove(account)
        let locked = LocalStorage(location: file, keys: MacStorageKeys(service: service))
        await #expect(throws: (any Error).self) { try await locked.load(window) }
        await #expect(throws: (any Error).self) { try await locked.save(.initial, for: UUID()) }
        // With the key back, everything is still there.
        try keychain.write(key, for: account)
        #expect(try await LocalStorage(location: file, keys: MacStorageKeys(service: service)).load(window) != nil)
    }
}
