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
        guard let data = UserDefaults.standard.data(forKey: name) else { return [] }
        try verifyOwner(space, context())
        let clear = try cipher().open(data, for: name, limit: 131072)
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
        try verifyOwner(space, context())
        let name = "downloads." + space.uuidString
        let prior = try receipts(in: space).filter { $0.id != receipt.id }
        let data = try JSONEncoder().encode([receipt] + prior.prefix(127))
        guard data.count <= 131072, receipt.destination != nil else { throw Failure.invalid }
        UserDefaults.standard.set(try cipher().seal(data, for: name), forKey: name)
    }

    /// Forgets a space's list without deleting the files.
    ///
    /// - Parameter space: The space explicitly selected for clearing.
    func clearReceipts(in space: UUID) {
        UserDefaults.standard.removeObject(forKey: "downloads." + space.uuidString)
    }
}
