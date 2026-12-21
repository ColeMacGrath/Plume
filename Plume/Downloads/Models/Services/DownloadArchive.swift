import Foundation

/// Encrypted, space-bound references to completed files in the app container.
struct DownloadArchive {
    /// The ordinary storage actor.
    let storage: LocalStorage
    /// The ordinary space identifier.
    let space: UUID

    /// Whether this space has a receipt archive to open, without decoding file details.
    var hasRecords: Bool {
        UserDefaults.standard.data(forKey: "downloads." + space.uuidString) != nil
    }
}

extension LocalStorage {
    /// Reads completed file references without opening any files.
    ///
    /// - Parameter space: The registered ordinary owner.
    /// - Returns: Up to 128 authenticated receipts in reverse completion order.
    /// - Throws: An error for an unavailable key, unknown space or malformed data.
    func receipts(in space: UUID) throws -> [DownloadReceipt] {
        let name = "downloads." + space.uuidString
        // Opening the store registers its initial space before the first receipt is checked.
        let key = try cipher()
        try verifyOwner(space, context())
        guard let stored = UserDefaults.standard.object(forKey: name) else { return [] }
        guard let data = stored as? Data else { throw Failure.invalid }
        let clear = try key.open(data, for: name, limit: 262144)
        let records = try JSONDecoder().decode([DownloadReceipt].self, from: clear)
        guard records.count <= 128, Set(records.map(\.id)).count == records.count,
            records.allSatisfy({ $0.destination != nil })
        else { throw Failure.invalid }
        return records
    }

    /// Prepends a completed receipt, keeping only the latest file references.
    ///
    /// - Parameters:
    ///   - receipt: The completed, quarantined file.
    ///   - space: The registered ordinary owner.
    /// - Throws: An error if validation, authentication or encoding fails.
    func record(_ receipt: DownloadReceipt, in space: UUID) throws {
        let name = "downloads." + space.uuidString
        let prior = try receipts(in: space).filter { $0.id != receipt.id }
        let data = try JSONEncoder().encode([receipt] + prior.prefix(127))
        guard data.count <= 262144, receipt.destination != nil else { throw Failure.invalid }
        UserDefaults.standard.set(try cipher().seal(data, for: name), forKey: name)
    }

    /// Forgets an authenticated receipt without touching the corresponding file.
    /// - Parameters:
    ///   - receipt: The selected completed entry.
    ///   - space: The registered ordinary owner.
    /// - Throws: An error if the archive or the matching record cannot be authenticated.
    func removeReceipt(_ receipt: DownloadReceipt, in space: UUID) throws {
        guard receipt.destination != nil else { throw Failure.invalid }
        let prior = try receipts(in: space)
        guard let existing = prior.first(where: { $0.id == receipt.id }) else { return }
        guard existing.matches(receipt) else { throw Failure.invalid }
        try writeReceipts(prior.filter { $0.id != receipt.id }, in: space)
    }

    /// Clears a verified space's archive except for completions still being processed by the list.
    /// - Parameters:
    ///   - space: The registered ordinary owner.
    ///   - preserving: File identifiers that must survive this clear operation.
    /// - Throws: An error if the archive cannot be authenticated.
    func clearReceipts(in space: UUID, preserving: Set<UUID> = []) throws {
        let prior = try receipts(in: space)
        try writeReceipts(prior.filter { preserving.contains($0.id) }, in: space)
    }

    private func writeReceipts(_ records: [DownloadReceipt], in space: UUID) throws {
        let name = "downloads." + space.uuidString
        if records.isEmpty {
            UserDefaults.standard.removeObject(forKey: name)
        } else {
            let data = try JSONEncoder().encode(records)
            guard data.count <= 262144 else { throw Failure.invalid }
            UserDefaults.standard.set(try cipher().seal(data, for: name), forKey: name)
        }
    }
}

extension DownloadReceipt {
    /// Whether both references identify the same file and authenticated metadata.
    /// - Parameter other: The selected or stored reference to compare.
    /// - Returns: True when the full references agree.
    nonisolated func matches(_ other: DownloadReceipt) -> Bool {
        id == other.id && name == other.name && folder == other.folder && site == other.site
            && caution == other.caution
    }
}
