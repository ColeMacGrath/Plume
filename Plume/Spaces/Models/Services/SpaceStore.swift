import Foundation
import SwiftData

/// Ordinary space metadata storage, separated from website contents.
protocol SpaceStore: Actor {
    /// Reads the ordered spaces.
    ///
    /// - Returns: All ordinary spaces.
    /// - Throws: A read or validation error.
    func spaces() throws -> [SpaceDetails]

    /// Writes metadata for an ordinary profile.
    ///
    /// - Parameter details: Validated space data, absent in private browsing.
    /// - Throws: A privacy, validation or storage error.
    func saveSpace(_ details: SpaceDetails?) throws
}

extension LocalStorage: SpaceStore {
    /// Lists ordinary spaces in display order.
    ///
    /// - Returns: Validated names and rules.
    /// - Throws: A storage or validation error.
    func spaces() throws -> [SpaceDetails] {
        let key = try cipher()
        return try context().fetch(FetchDescriptor<SpaceArchive>()).map { try $0.read(key: key) }.sorted {
            $0.position < $1.position
        }
    }

    /// Saves one ordinary space with its rules.
    ///
    /// - Parameter details: Replacement metadata, or nil for private browsing.
    /// - Throws: An error for private, invalid or unwritable data.
    func saveSpace(_ details: SpaceDetails?) throws {
        guard let details else { throw Failure.privateSession }
        let record = try SpaceArchive(details, key: cipher())
        let context = try context()
        let id = record.id
        let rows = try context.fetch(FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id }))
        guard rows.count <= 1 else { throw Failure.invalid }
        if let existing = rows.first {
            existing.payload = record.payload
        } else {
            context.insert(record)
        }
        if context.hasChanges { try context.save() }
    }
}

extension SpaceArchive {
    /// Registers the first ordinary space while preserving any existing rules.
    ///
    /// - Parameters:
    ///   - id: The initial WebKit profile identifier.
    ///   - context: The store's initialization context.
    ///   - key: The verified storage key.
    /// - Throws: A storage or validation error.
    static func register(_ id: UUID, using context: ModelContext, key: StorageCipher) throws {
        let rows = try context.fetch(FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id }))
        guard rows.count <= 1 else { throw LocalStorage.Failure.invalid }
        if let saved = rows.first {
            _ = try saved.read(key: key)
            return
        }
        context.insert(try SpaceArchive(SpaceDetails(id: id, name: "Personal", position: 0), key: key))
    }
}
