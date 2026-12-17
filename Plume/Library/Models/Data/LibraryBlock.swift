import Foundation
import SwiftData

/// One visit or bookmark, including its optional small image.
nonisolated struct LibraryEntry: Codable, Equatable, Sendable {
    /// Stable identity within a collection.
    var id = UUID()
    /// A checked HTTPS address when saved or restored.
    let address: String
    /// A short name for display and search.
    var title: String
    /// When this visit or bookmark was added.
    var date = Date()
    /// Optional image bytes kept with the entry for deletion.
    var picture: Data?

    /// Checks fields before accepting a record.
    ///
    /// - Throws: A validation error for an unsafe address or excessive content.
    func validate() throws {
        guard address.utf8.count <= WebAddress.limit, title.utf8.count <= 1024,
            title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            (picture?.count ?? 0) <= 65536,
            let url = URL(string: address, encodingInvalidCharacters: false), url.scheme?.lowercased() == "https",
            WebAddress(url) != nil, date.timeIntervalSinceReferenceDate.isFinite,
            (Date.distantPast...Date.distantFuture).contains(date)
        else { throw LocalStorage.Failure.invalid }
    }

    /// The case-insensitive text searched by the library.
    var searchable: String { (title + "\n" + address).lowercased() }
}

/// The two independently managed collections within a space.
nonisolated enum LibraryCollection: Int, Codable, Sendable {
    /// Visits in recording order.
    case history
    /// Explicitly saved destinations.
    case bookmarks
}

/// A bounded group of entries with an independent text index for fast rejection.
@Model nonisolated final class LibraryBlock {
    /// Maximum number of records decoded for one matching block.
    static let capacity = 256
    private static let indexLimit = 4 * 1024 * 1024
    private static let byteLimit = 32 * 1024 * 1024
    /// The owning ordinary space.
    var space: UUID
    /// The raw collection value.
    var kind: Int
    /// A monotonically increasing position within the collection.
    var position: Int
    /// Encoded identities for duplicate checks without loading pictures.
    var identities: Data
    /// Folded search text, excluding pictures.
    var index: Data
    /// Entries in recording order.
    var payload: Data

    /// Creates a packed group for one collection.
    ///
    /// - Parameters:
    ///   - space: The ordinary space.
    ///   - collection: The target collection.
    ///   - position: The group's position in its collection.
    ///   - entries: Previously validated values.
    /// - Throws: An encoding error.
    init(space: UUID, collection: LibraryCollection, position: Int, entries: [LibraryEntry]) throws {
        self.space = space
        kind = collection.rawValue
        self.position = position
        identities = try JSONEncoder().encode(entries.map(\.id))
        let text = Data(entries.map(\.searchable).joined(separator: "\n").utf8)
        guard text.count <= Self.indexLimit else { throw LocalStorage.Failure.invalid }
        index = text
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(entries)
        guard data.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        payload = data
    }

    /// Checks the size of the search index before scanning it.
    ///
    /// - Parameter needle: The folded text to find.
    /// - Returns: Whether a record could match.
    /// - Throws: A validation error if the stored index exceeds its limit.
    func mayContain(_ needle: Data) throws -> Bool {
        let text = index
        guard text.count <= Self.indexLimit else { throw LocalStorage.Failure.invalid }
        return needle.isEmpty || text.range(of: needle) != nil
    }

    /// Reads the contents of one block.
    ///
    /// - Returns: Stored entries in recording order.
    /// - Throws: A decoding or size error.
    func entries() throws -> [LibraryEntry] {
        guard payload.count <= Self.byteLimit, position > 0, LibraryCollection(rawValue: kind) != nil
        else { throw LocalStorage.Failure.invalid }
        let values = try JSONDecoder().decode([LibraryEntry].self, from: payload)
        guard (1...Self.capacity).contains(values.count) else { throw LocalStorage.Failure.invalid }
        for value in values { try value.validate() }
        guard try ids() == values.map(\.id) else { throw LocalStorage.Failure.invalid }
        return values
    }

    /// Reads the small identity list independently from the entries.
    ///
    /// - Returns: The unique entry identifiers within this block.
    /// - Throws: A decoding or validation error.
    func ids() throws -> [UUID] {
        guard identities.count <= Self.capacity * 40 else { throw LocalStorage.Failure.invalid }
        let ids = try JSONDecoder().decode([UUID].self, from: identities)
        guard !ids.isEmpty, ids.count <= Self.capacity, Set(ids).count == ids.count else {
            throw LocalStorage.Failure.invalid
        }
        return ids
    }
}
