import CryptoKit
import Foundation
import Security
import SwiftData

/// The public reference to a database key and a check that it still opens this database.
@Model nonisolated final class StorageIdentity {
    /// Random account name in the local Keychain.
    var account: UUID
    /// The authenticated format byte, or an empty message for legacy stores.
    var check: Data

    /// Creates a reference for a newly protected store.
    ///
    /// - Parameter cipher: The key to verify on future launches.
    /// - Throws: An encryption error.
    init(_ cipher: StorageCipher) throws {
        account = cipher.account
        check = try cipher.seal(Data([1]), for: "identity")
    }
}

/// Protects a single store with a fresh random nonce for each value.
nonisolated struct StorageCipher: Sendable {
    /// Public identifier, independent of browsing profiles.
    let account: UUID
    private let key: SymmetricKey

    /// Creates a cipher with a Keychain item or an ephemeral test key.
    ///
    /// - Parameters:
    ///   - account: A unique key reference.
    ///   - key: The random 256-bit key.
    /// - Throws: A key error if a source offers anything other than 256 bits.
    init(account: UUID, key: SymmetricKey) throws {
        guard key.bitCount == 256 else { throw LocalStorage.Failure.keyUnavailable }
        self.account = account
        self.key = key
    }

    private func label(_ purpose: String) -> Data {
        Data("Plume.1.\(account.uuidString).\(purpose)".utf8)
    }

    /// Encrypts a value and authenticates its destination.
    ///
    /// - Parameters:
    ///   - data: The validated bytes.
    ///   - purpose: The owner and field, supplied by the caller.
    /// - Returns: The nonce, ciphertext and tag.
    /// - Throws: An encryption or representation error.
    func seal(_ data: Data, for purpose: String) throws -> Data {
        guard let bytes = try AES.GCM.seal(data, using: key, authenticating: label(purpose)).combined else {
            throw LocalStorage.Failure.invalid
        }
        return bytes
    }

    /// Checks the size, authentication tag and destination before returning any plaintext.
    ///
    /// - Parameters:
    ///   - data: Combined bytes from storage.
    ///   - purpose: Expected owner and field.
    ///   - limit: Maximum accepted message size before encryption.
    /// - Returns: The verified plaintext.
    /// - Throws: A validation error for invalid, oversized or unauthenticated data.
    func open(_ data: Data, for purpose: String, limit: Int) throws -> Data {
        guard data.count >= 28, data.count - 28 <= limit else { throw LocalStorage.Failure.invalid }
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: label(purpose))
        } catch {
            throw LocalStorage.Failure.invalid
        }
    }
}

/// The key source for local stores and their offline backups.
nonisolated protocol StorageKeys: Sendable {
    /// Adds a fresh key under a new random name.
    ///
    /// - Returns: A cipher ready for the first save.
    /// - Throws: An error if secure storage is unavailable.
    func create() throws -> StorageCipher

    /// Opens a key without creating a replacement.
    ///
    /// - Parameter account: The reference in the database or backup.
    /// - Returns: A cipher for this account.
    /// - Throws: An error for a missing, invalid or inaccessible key.
    func existing(_ account: UUID) throws -> StorageCipher
}

/// Uses the local Mac Keychain from the storage actor, without synchronization.
nonisolated struct MacStorageKeys: StorageKeys {
    private let service: String

    /// Scopes keys to the signed app or a disposable test service.
    ///
    /// - Parameter service: The Keychain service name.
    init(service: String) {
        self.service = service
    }

    private func query(_ account: UUID) -> [String: Any] {
        // The signed app has no provisioned keychain access group. Use SecItem's macOS default.
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.uuidString,
        ]
    }

    func create() throws -> StorageCipher {
        let account = UUID()
        let key = SymmetricKey(size: .bits256)
        var fields = query(account)
        // The copy for Security is made inside the key's bounded byte access.
        fields[kSecValueData as String] = unsafe key.withUnsafeBytes { unsafe Data($0) }
        guard SecItemAdd(fields as CFDictionary, nil) == errSecSuccess else {
            throw LocalStorage.Failure.keyUnavailable
        }
        return try StorageCipher(account: account, key: key)
    }

    func existing(_ account: UUID) throws -> StorageCipher {
        var fields = query(account)
        fields[kSecReturnData as String] = true
        var item: CFTypeRef?
        // Security writes a retained result only into this local variable during the synchronous call.
        let status = unsafe SecItemCopyMatching(fields as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data, data.count == 32 else {
            throw LocalStorage.Failure.keyUnavailable
        }
        return try StorageCipher(account: account, key: SymmetricKey(data: data))
    }
}

#if DEBUG
    /// A process-only key for isolated stores that reopen within a test run.
    nonisolated struct FakeStorageKeys: StorageKeys {
        private static let key = SymmetricKey(size: .bits256)

        func create() throws -> StorageCipher { try existing(UUID()) }

        func existing(_ account: UUID) throws -> StorageCipher { try StorageCipher(account: account, key: Self.key) }
    }
#endif

#if DEBUG
    /// A separate local key shared by the two launches of the synthetic window test.
    nonisolated struct WindowTestKeys: StorageKeys {
        private let keys = MacStorageKeys(service: "Plume Debug window tests")

        func create() throws -> StorageCipher {
            let name = "windowTestKeyAccount"
            if let value = UserDefaults.standard.string(forKey: name), let id = UUID(uuidString: value) {
                return try existing(id)
            }
            let key = try keys.create()
            UserDefaults.standard.set(key.account.uuidString, forKey: name)
            return key
        }

        func existing(_ account: UUID) throws -> StorageCipher { try keys.existing(account) }
    }
#endif
