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
        guard let recorded = try recorded(key) else { return false }
        let digest = Data(SHA256.hash(data: data))
        if recorded == digest { return true }
        // Two digests mean that a file was being replaced.
        return recorded.count == 2 * digest.count && (recorded.prefix(32) == digest || recorded.suffix(32) == digest)
    }

    /// Reads whether a decision was ever recorded, which tells a deleted file from one that never existed.
    /// - Returns: False when nothing was recorded under this name.
    /// - Throws: A Keychain access error.
    static func exists(_ key: String) throws -> Bool { try recorded(key) != nil }

    private static func recorded(_ key: String) throws -> Data? {
        #if DEBUG
            return memory.withLock { $0[key] }
        #else
            var attributes = query(key)
            attributes[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = unsafe SecItemCopyMatching(attributes as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess, let digest = result as? Data else {
                throw LocalStorage.Failure.keyUnavailable
            }
            return digest
        #endif
    }

    /// Records a new decision before publishing its file.
    ///
    /// An interrupted write invalidates the old copy, unless the old copy is named too. Then both count until the
    /// file is in place and its own receipt replaces this one.
    ///
    /// - Parameters:
    ///   - data: The new file.
    ///   - key: The name of the decision.
    ///   - previous: The file it replaces, when losing both would be worse than keeping the old one.
    /// - Throws: A Keychain error if the receipt cannot be created or replaced.
    static func record(_ data: Data, key: String, replacing previous: Data? = nil) throws {
        var digest = Data(SHA256.hash(data: data))
        if let previous { digest += Data(SHA256.hash(data: previous)) }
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
