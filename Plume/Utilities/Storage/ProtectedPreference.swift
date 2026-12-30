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
            async let receipts: Void = DecisionReceipt.prepare()
            cipher = try await database.cipher()
            await receipts
        }
    #endif

    /// What Plume found where a choice is kept.
    enum Stored<Value> {
        /// Nobody ever chose.
        case absent
        /// The choice.
        case value(Value)
        /// There is a choice, but this installation can’t open or understand it.
        case unreadable
    }

    /// Opens a bounded record and tells a missing choice from an unreadable one.
    ///
    /// - Parameters:
    ///   - key: The name of the choice.
    ///   - defaults: The preferences to read.
    /// - Returns: The choice, or why there is none.
    static func stored<T: Decodable>(_ key: String, in defaults: UserDefaults?) -> Stored<T> {
        guard let found = defaults?.object(forKey: "protected." + key) else { return .absent }
        guard let data = found as? Data, let clear = try? cipher?.open(data, for: key, limit: 131_072),
            let value = try? JSONDecoder().decode(T.self, from: clear)
        else { return .unreadable }
        return .value(value)
    }

    /// Opens a bounded record.
    ///
    /// A different space or preference cannot authenticate it.
    static func read<T: Decodable>(_ key: String, in defaults: UserDefaults?) -> T? {
        guard case .value(let value) = stored(key, in: defaults) as Stored<T> else { return nil }
        return value
    }

    /// Replaces one choice and retires its earlier index only after verifying the new representation.
    ///
    /// - Parameters:
    ///   - value: The complete choice.
    ///   - key: Its name.
    ///   - defaults: The preferences to change, or nil for a session that keeps nothing.
    /// - Returns: False when the earlier choice is still there.
    @discardableResult static func write<T: Encodable>(_ value: T, key: String, in defaults: UserDefaults?) -> Bool {
        guard let defaults else { return true }
        guard let cipher, let bytes = try? JSONEncoder().encode(value), bytes.count <= 131_072,
            let payload = try? cipher.seal(bytes, for: key)
        else { return false }
        defaults.set(payload, forKey: "protected." + key)
        guard defaults.data(forKey: "protected." + key) == payload else { return false }
        defaults.removeObject(forKey: key)
        return true
    }

    /// Removes current and retired formats during a reset.
    static func clear(_ key: String, in defaults: UserDefaults?) {
        defaults?.removeObject(forKey: "protected." + key)
        defaults?.removeObject(forKey: key)
    }
}
