import Foundation
import SwiftData

/// The local metadata of an ordinary space, independent of WebKit cookies.
nonisolated struct SpaceDetails: Codable, Equatable, Sendable {
    /// The ordinary space identifier.
    let id: UUID
    /// A user-supplied name.
    var name: String
    /// The position among the owner's spaces.
    var position: Int
    /// Exact HTTPS authorities where ordinary page scripts should stay blocked.
    var blockedScripts: Set<String> = []

    /// Checks bounds and refuses ambiguous or partial site rules.
    ///
    /// - Throws: A validation error for malformed metadata.
    func validate() throws {
        guard id.uuidString != "00000000-0000-0000-0000-000000000000",
            (1...256).contains(name.utf8.count),
            name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
            (0..<1000).contains(position), blockedScripts.count <= 10000,
            blockedScripts.allSatisfy({ site in
                guard let url = URL(string: "https://" + site, encodingInvalidCharacters: false) else { return false }
                return WebAddress(url)?.authority == site
            })
        else { throw LocalStorage.Failure.invalid }
    }

    /// Creates space metadata for validation before storage.
    ///
    /// - Parameters:
    ///   - id: The ordinary profile identity.
    ///   - name: The visible name.
    ///   - position: The order in the list of spaces.
    ///   - blockedScripts: Authorities whose scripts are disabled.
    init(id: UUID, name: String, position: Int, blockedScripts: Set<String> = []) {
        self.id = id
        self.name = name
        self.position = position
        self.blockedScripts = blockedScripts
    }

    /// Reads each rule once so duplicate entries cannot bypass the count limit.
    ///
    /// - Parameter decoder: The local record or backup decoder.
    /// - Throws: A decoding error or a rejection of oversized or repeated rules.
    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        position = try fields.decode(Int.self, forKey: .position)
        var rules = try fields.nestedUnkeyedContainer(forKey: .blockedScripts)
        guard (rules.count ?? 0) <= 10000 else { throw LocalStorage.Failure.invalid }
        while !rules.isAtEnd {
            guard blockedScripts.count < 10000,
                try blockedScripts.insert(rules.decode(String.self)).inserted
            else { throw LocalStorage.Failure.invalid }
        }
    }
}

/// A validated space and its privacy rules, saved together.
@Model nonisolated final class SpaceArchive {
    // 10,000 ASCII authorities of up to 259 bytes plus JSON and metadata.
    private static let byteLimit = 3 * 1024 * 1024

    /// The space identifier used for lookup.
    var id: UUID
    /// Encoded metadata, with no WebKit storage or permission grants.
    var payload: Data

    /// Creates a local space record.
    ///
    /// - Parameter details: Metadata from the owner or a backup.
    /// - Throws: Validation or encoding errors.
    init(_ details: SpaceDetails) throws {
        try details.validate()
        id = details.id
        let data = try JSONEncoder().encode(details)
        guard data.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        payload = data
    }

    /// Decodes a space while checking its identity.
    ///
    /// - Returns: Validated metadata.
    /// - Throws: An error for malformed or inconsistent data.
    func read() throws -> SpaceDetails {
        guard payload.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        let details = try JSONDecoder().decode(SpaceDetails.self, from: payload)
        try details.validate()
        guard details.id == id else { throw LocalStorage.Failure.invalid }
        return details
    }
}
