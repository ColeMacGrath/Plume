import Foundation

/// The local encrypted record, excluded from transferable backups.
extension LocalStorage {
    nonisolated static var linkKey: String { "external.routes.v1" }

    /// Separates a missing preference from a corrupt or oversized record.
    ///
    /// - Parameter value: The stored preference before decryption.
    /// - Returns: Sealed bytes, or nil on first use.
    /// - Throws: A validation failure for an unexpected type or size.
    nonisolated static func linkEnvelope(_ value: Any?) throws -> Data? {
        guard let value else { return nil }
        guard let bytes = value as? Data, (28...131100).contains(bytes.count) else { throw Failure.invalid }
        return bytes
    }

    /// Reads rules only with the verified key of this installation.
    ///
    /// - Returns: Saved destinations or an empty list on first use.
    /// - Throws: A key, decoding or authentication error.
    func linkRules() throws -> [LinkRule] {
        guard let bytes = try Self.linkEnvelope(UserDefaults.standard.object(forKey: Self.linkKey)) else { return [] }
        let data = try cipher().open(bytes, for: Self.linkKey, limit: 131072)
        return try JSONDecoder().decode([LinkRule].self, from: data)
    }

    /// Removes rules that this installation can’t open.
    ///
    /// The next sync then starts over and brings back what iCloud has. It must not take the missing rules for deleted
    /// ones and remove them from the other devices.
    ///
    /// - Parameter environments: The sync histories to forget.
    /// - Throws: A file or Keychain error, with the rules still in place.
    func discardLinks(environments: [SyncEnvironment] = [.development, .production]) throws {
        for environment in environments {
            try DurableRecord.remove(environment.checkpointKey)
        }
        UserDefaults.standard.removeObject(forKey: Self.linkKey)
    }

    /// Seals the complete replacement before changing the local preference.
    ///
    /// - Parameter rules: The editor's validated list.
    /// - Throws: A size, encoding or encryption error.
    func saveLinks(_ rules: [LinkRule]) throws {
        let data = try JSONEncoder().encode(rules)
        guard data.count <= 131072 else { throw Failure.invalid }
        UserDefaults.standard.set(try cipher().seal(data, for: Self.linkKey), forKey: Self.linkKey)
        syncChanged?()
    }
}
