import Foundation

/// Binds a small preference to both its purpose and the installation's verified database key.
enum ProtectedPreference {
    /// Set before ordinary spaces open. Unverified installations never save or reuse site choices.
    #if DEBUG
        static let cipher = try? FakeStorageKeys().create()
    #else
        private(set) static var cipher: StorageCipher?

        /// Loads the authenticated installation key off the main actor before creating browser windows.
        /// - Parameter database: The ordinary database used for recovery.
        /// - Throws: A database or Keychain error, leaving saved choices unavailable.
        static func prepare(_ database: LocalStorage) async throws {
            cipher = try await database.cipher()
        }
    #endif

    /// Opens a bounded record.
    ///
    /// A different space or preference cannot authenticate it.
    static func read<T: Decodable>(_ key: String, in defaults: UserDefaults?) -> T? {
        guard let data = defaults?.data(forKey: "protected." + key),
            let clear = try? cipher?.open(data, for: key, limit: 131_072)
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: clear)
    }

    /// Replaces one choice and retires its earlier index only after verifying the new representation.
    static func write<T: Encodable>(_ value: T, key: String, in defaults: UserDefaults?) {
        guard let defaults, let cipher, let bytes = try? JSONEncoder().encode(value), bytes.count <= 131_072,
            let payload = try? cipher.seal(bytes, for: key)
        else { return }
        defaults.set(payload, forKey: "protected." + key)
        if defaults.data(forKey: "protected." + key) == payload { defaults.removeObject(forKey: key) }
    }

    /// Removes current and retired formats during a reset.
    static func clear(_ key: String, in defaults: UserDefaults?) {
        defaults?.removeObject(forKey: "protected." + key)
        defaults?.removeObject(forKey: key)
    }
}
