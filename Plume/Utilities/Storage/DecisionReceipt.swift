import CryptoKit
import Foundation
import Synchronization

/// Keeps a digest of the last approved ciphertext outside preferences and backup files.
///
/// Restoring both the Keychain and app container together remains outside this check.
nonisolated enum DecisionReceipt {
    #if DEBUG
        private static let memory = Mutex<[String: Data]>([:])
    #else
        private static let keychain = ReceiptCache(
            Keychain(service: (Bundle.main.bundleIdentifier ?? "Plume") + ".decisions"))

        /// Reads the receipts that windows need while they open, away from the main actor.
        ///
        /// They belong to switches, work sign-ins and Safari extensions. The others are read when they are used.
        @concurrent static func prepare() async {
            keychain.warm { name in ["switch.", "work.", "extension."].contains { name.hasPrefix($0) } }
        }
    #endif

    /// Compares the last recorded decision with an already authenticated local value.
    /// - Returns: False when the item is missing or has been replaced.
    /// - Throws: A Keychain access error. Do not authorize a request in that case.
    static func matches(_ data: Data, key: String) throws -> Bool {
        guard let recorded = try recorded(key) else { return false }
        let digest = Data(SHA256.hash(data: data))
        if recorded == digest { return true }
        // Two digests mean that an earlier version of Plume stopped while it replaced a file.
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
            return try keychain.read(key)
        #endif
    }

    /// Forgets one decision, so the next one starts from nothing.
    ///
    /// - Parameter key: The name of the decision.
    /// - Throws: A Keychain error when it is still there.
    static func remove(_ key: String) throws {
        #if DEBUG
            memory.withLock { $0[key] = nil }
        #else
            try keychain.remove(key)
        #endif
    }

    /// Forgets every decision of a deleted space.
    ///
    /// - Parameter space: The space, whose identifier is part of each name.
    /// - Throws: A Keychain error when some of them are still there.
    static func forget(space: UUID) throws {
        let mark = space.uuidString
        #if DEBUG
            try checkRefusal(mark)
            memory.withLock { items in items = items.filter { !$0.key.contains(mark) } }
        #else
            for name in try keychain.accounts() where name.contains(mark) { try keychain.remove(name) }
        #endif
    }

    /// Records a new decision before publishing its file.
    ///
    /// An interrupted write invalidates the old copy. Use ``DurableRecord`` when losing both would lock someone out.
    ///
    /// - Parameters:
    ///   - data: The new file.
    ///   - key: The name of the decision.
    /// - Throws: A Keychain error if the receipt cannot be created or replaced.
    static func record(_ data: Data, key: String) throws {
        let digest = Data(SHA256.hash(data: data))
        #if DEBUG
            try checkRefusal(key)
            memory.withLock { $0[key] = digest }
        #else
            try keychain.write(digest, for: key)
        #endif
    }

    #if DEBUG
        private static let refused = Mutex<Set<String>>([])

        /// Makes the Keychain refuse every change to the decisions of one space, for tests.
        ///
        /// - Parameters:
        ///   - space: The space, whose identifier is part of each name.
        ///   - refuses: Whether changes fail.
        static func refuse(_ space: UUID, _ refuses: Bool) {
            refused.withLock {
                if refuses { $0.insert(space.uuidString) } else { $0.remove(space.uuidString) }
            }
        }

        private static func checkRefusal(_ key: String) throws {
            guard refused.withLock({ marks in !marks.contains { key.contains($0) } }) else {
                throw LocalStorage.Failure.keyUnavailable
            }
        }

        /// Leaves the receipt of an earlier version that stopped between two values.
        ///
        /// - Parameters:
        ///   - data: The new file.
        ///   - previous: The file it was replacing.
        ///   - key: The name of the decision.
        static func interrupt(_ data: Data, replacing previous: Data, key: String) {
            memory.withLock { $0[key] = Data(SHA256.hash(data: data)) + Data(SHA256.hash(data: previous)) }
        }
    #endif
}
