import CryptoKit
import Foundation
import Security
import Synchronization

/// Keeps a digest of the last approved ciphertext outside preferences and backup files.
///
/// Restoring both the Keychain and app container together remains outside this check.
nonisolated enum DecisionReceipt {
    #if DEBUG
        private static let memory = Mutex<[String: Data]>([:])
    #else
        private static func query(_ key: String) -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Plume") + ".decisions",
                kSecAttrAccount as String: key,
                kSecAttrSynchronizable as String: false,
            ]
        }
    #endif

    /// Compares the last recorded decision with an already authenticated local value.
    /// - Returns: False when the item is missing or has been replaced.
    /// - Throws: A Keychain access error. Do not authorize a request in that case.
    static func matches(_ data: Data, key: String) throws -> Bool {
        let digest = Data(SHA256.hash(data: data))
        #if DEBUG
            return memory.withLock { $0[key] == digest }
        #else
            var attributes = query(key)
            attributes[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = unsafe SecItemCopyMatching(attributes as CFDictionary, &result)
            if status == errSecItemNotFound { return false }
            guard status == errSecSuccess else { throw LocalStorage.Failure.keyUnavailable }
            return result as? Data == digest
        #endif
    }

    /// Records a new decision before publishing its file.
    ///
    /// An interrupted write invalidates the old copy.
    /// - Throws: A Keychain error if the receipt cannot be created or replaced.
    static func record(_ data: Data, key: String) throws {
        let digest = Data(SHA256.hash(data: data))
        #if DEBUG
            memory.withLock { $0[key] = digest }
        #else
            var attributes = query(key)
            let update = [kSecValueData as String: digest]
            var status = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
            if status == errSecItemNotFound {
                attributes[kSecValueData as String] = digest
                status = SecItemAdd(attributes as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw LocalStorage.Failure.keyUnavailable }
        #endif
    }
}
