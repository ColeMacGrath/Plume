import Foundation
import SwiftData

/// Ordinary space metadata storage, separated from website contents.
protocol SpaceStore: Actor {
    /// Reads the ordered spaces.
    ///
    /// - Returns: All ordinary spaces.
    /// - Throws: A read or validation error.
    func spaces() throws -> [SpaceDetails]

    /// Reads one space without opening the others.
    ///
    /// - Parameter id: The space.
    /// - Returns: Its name and rules.
    /// - Throws: An error when it doesn’t exist or can’t be read.
    func space(_ id: UUID) throws -> SpaceDetails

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

    func space(_ id: UUID) throws -> SpaceDetails {
        // The first use of a new database registers its first space, so this comes before the search.
        let key = try cipher()
        let rows = try context().fetch(FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id }))
        guard rows.count == 1, let row = rows.first else { throw Failure.invalid }
        return try row.read(key: key)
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
        // Another first space would sit beside the person’s own one and take over its windows.
        guard try context.fetchCount(FetchDescriptor<SpaceArchive>()) == 0 else { throw LocalStorage.Failure.invalid }
        context.insert(try SpaceArchive(SpaceDetails(id: id, name: "Personal", position: 0), key: key))
    }
}

extension LocalStorage {
    /// The receipt that names the first space, outside the preferences that can lose it.
    private static var primaryReceipt: String { "primary.space" }

    /// Confirms which space the ordinary windows belong to, before anything opens a website store.
    ///
    /// - Parameter saved: The identifier in the preferences, if there is a usable one.
    /// - Returns: The first space, or the saved value on a new installation, which has no spaces yet.
    /// - Throws: ``Failure/invalid`` when several spaces could be the first one, or a storage or Keychain error.
    func primarySpace(saved: UUID?) throws -> UUID? {
        let known = try spaces().map(\.id)
        guard !known.isEmpty else { return saved }
        func mark(_ id: UUID) -> Data { Data(id.uuidString.utf8) }
        if let id = try known.first(where: { try DecisionReceipt.matches(mark($0), key: Self.primaryReceipt) }) {
            return id
        }
        // A first space can’t be deleted, so the only one there is must be it.
        guard let id = saved.flatMap({ known.contains($0) ? $0 : nil }) ?? (known.count == 1 ? known[0] : nil) else {
            throw Failure.invalid
        }
        try DecisionReceipt.record(mark(id), key: Self.primaryReceipt)
        return id
    }
}
