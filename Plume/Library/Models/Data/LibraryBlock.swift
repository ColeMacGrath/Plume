import Foundation
import SwiftData

/// One visit, archived tab or bookmark, including its optional small image.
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
    /// An optional, searchable bookmark folder kept inside the protected record.
    var folder: String?
    /// The validated destination without treating a search phrase as an address.
    var destination: WebAddress? {
        guard let url = URL(string: address, encodingInvalidCharacters: false),
            url.scheme?.lowercased() == "https"
        else { return nil }
        return WebAddress(url)
    }

    /// Checks fields before accepting a record.
    ///
    /// - Throws: A validation error for an unsafe address or excessive content.
    func validate() throws {
        guard address.utf8.count <= WebAddress.limit, title.utf8.count <= 1024,
            title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            !title.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
            (folder?.utf8.count ?? 0) <= 128,
            folder?.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            folder?.unicodeScalars.contains(where: { $0.properties.isBidiControl }) != true,
            (picture?.count ?? 0) <= 65536,
            let url = URL(string: address, encodingInvalidCharacters: false), url.scheme?.lowercased() == "https",
            WebAddress(url) != nil, date.timeIntervalSinceReferenceDate.isFinite,
            (Date.distantPast...Date.distantFuture).contains(date)
        else { throw LocalStorage.Failure.invalid }
    }

    /// The case-insensitive text searched by the library.
    ///
    /// It holds everything that ``isVisible(for:)`` looks at.
    var searchable: String { (title + "\n" + address + (folder.map { "\n" + $0 } ?? "")).lowercased() }

    /// Whether a phrase stands in a part that a result shows.
    ///
    /// The query and fragment of an address are never shown, so a match only there would be a riddle.
    ///
    /// - Parameter phrase: The typed words.
    /// - Returns: True for a match in the title, folder, site or path.
    func isVisible(for phrase: String) -> Bool {
        if title.localizedCaseInsensitiveContains(phrase) || folder?.localizedCaseInsensitiveContains(phrase) == true {
            return true
        }
        guard let site = destination else { return false }
        return site.authority.localizedCaseInsensitiveContains(phrase)
            || site.url.path().localizedCaseInsensitiveContains(phrase)
    }
}

/// The independently indexed collections within a space.
nonisolated enum LibraryCollection: Int, Codable, Sendable {
    /// Visits in recording order.
    case history
    /// Explicitly saved destinations.
    case bookmarks
    /// Dormant destinations cleared together with history.
    case archive
}

/// A bounded group of entries with an independent text index for fast rejection.
@Model nonisolated final class LibraryBlock {
    /// Maximum number of records when pictures or large text are present.
    static let capacity = 256
    /// Upper bound when every entry fits in a small text record.
    static let textCapacity = 512

    /// Chooses how many validated entries to encode without growing picture blocks.
    ///
    /// - Parameter values: The remaining entries in recording order.
    /// - Returns: A prefix count that preserves the byte limits.
    static func packingCount(_ values: ArraySlice<LibraryEntry>) -> Int {
        let group = values.prefix(textCapacity)
        if group.count > capacity
            && group.allSatisfy({ $0.picture == nil && $0.address.utf8.count + $0.title.utf8.count <= 2048 })
        {
            return group.count
        }
        return min(group.count, capacity)
    }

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

    private func label(_ field: String) -> String {
        "library.\(space.uuidString).\(kind).\(position).\(field)"
    }

    /// Encrypts a freshly encoded block before inserting it into a context.
    ///
    /// - Parameter cipher: The verified database key.
    /// - Throws: An encryption error.
    func protect(using cipher: StorageCipher) throws {
        let names = try Self.decodeIDs(identities).map { $0.uuidString.uppercased() }
        let canonical = Data(("[\"" + names.joined(separator: "\",\"") + "\"]").utf8)
        identities = try cipher.seal(canonical, for: label("ids"))
        index = try cipher.seal(index, for: label("index"))
        payload = try cipher.seal(payload, for: label("entries"))
    }

    /// Checks one new identifier without parsing the entire collection on every visit.
    ///
    /// - Parameters:
    ///   - id: The new entry identifier.
    ///   - cipher: The verified database key.
    /// - Returns: Whether the authenticated canonical list already includes this identifier.
    /// - Throws: A validation error for a damaged list.
    func contains(_ id: UUID, using cipher: StorageCipher) throws -> Bool {
        let bytes = try cipher.open(identities, for: label("ids"), limit: Self.textCapacity * 40)
        guard bytes.count >= 40, (bytes.count - 1).isMultiple(of: 39) else { throw LocalStorage.Failure.invalid }
        return bytes.range(of: Data(id.uuidString.uppercased().utf8)) != nil
    }

    /// Checks the size of the search index before scanning it.
    ///
    /// - Parameters:
    ///   - needle: The folded text to find.
    ///   - cipher: The verified database key.
    /// - Returns: Whether a record could match.
    /// - Throws: A validation error if the stored index exceeds its limit.
    func mayContain(_ needle: Data, using cipher: StorageCipher) throws -> Bool {
        let text = try cipher.open(index, for: label("index"), limit: Self.indexLimit)
        guard text.count <= Self.indexLimit else { throw LocalStorage.Failure.invalid }
        return needle.isEmpty || text.range(of: needle) != nil
    }

    /// Reads the contents of one block.
    ///
    /// - Parameter cipher: The verified database key.
    /// - Returns: Stored entries in recording order.
    /// - Throws: A decoding or size error.
    func entries(using cipher: StorageCipher) throws -> [LibraryEntry] {
        let payload = try cipher.open(self.payload, for: label("entries"), limit: Self.byteLimit)
        guard payload.count <= Self.byteLimit, position > 0, LibraryCollection(rawValue: kind) != nil
        else { throw LocalStorage.Failure.invalid }
        let values = try JSONDecoder().decode([LibraryEntry].self, from: payload)
        guard !values.isEmpty, Self.packingCount(values[...]) == values.count else {
            throw LocalStorage.Failure.invalid
        }
        for value in values { try value.validate() }
        guard try ids(using: cipher) == values.map(\.id) else { throw LocalStorage.Failure.invalid }
        return values
    }

    /// Reads the small identity list independently from the entries.
    ///
    /// - Parameter cipher: The verified database key.
    /// - Returns: The unique entry identifiers within this block.
    /// - Throws: A decoding or validation error.
    func ids(using cipher: StorageCipher) throws -> [UUID] {
        let clear = try cipher.open(identities, for: label("ids"), limit: Self.textCapacity * 40)
        return try Self.decodeIDs(clear)
    }

    private static func decodeIDs(_ identities: Data) throws -> [UUID] {
        guard identities.count <= Self.textCapacity * 40 else { throw LocalStorage.Failure.invalid }
        let ids = try JSONDecoder().decode([UUID].self, from: identities)
        guard !ids.isEmpty, ids.count <= Self.textCapacity, Set(ids).count == ids.count else {
            throw LocalStorage.Failure.invalid
        }
        return ids
    }
}
