import Foundation
import SwiftData

/// The local metadata of an ordinary space, independent of WebKit cookies.
nonisolated struct SpaceDetails: Codable, Equatable, Sendable {
    /// The ordinary space identifier.
    let id: UUID
    /// A user-supplied name.
    var name: String
    /// The position among the user’s spaces.
    var position: Int
    /// A preset or an opaque custom tint.
    var tint: SpaceTint = .lagoon
    /// An ordinary space’s optional mark, independent of its name.
    var icon: SpaceIcon?
    /// Exact HTTPS authorities where ordinary page scripts should stay blocked.
    var blockedScripts: Set<String> = []

    /// Local HTTPS authorities where the user enabled autoplay.
    var autoplaySites: Set<String> = []

    /// Local HTTPS authorities that may save files without asking each time.
    var downloadSites: Set<String> = []

    /// Exact user-approved HTTP destinations stored only on the local device.
    var httpSites: Set<String> = []

    /// Checks bounds and refuses ambiguous or partial site rules.
    ///
    /// - Throws: A validation error for malformed metadata.
    func validate() throws {
        guard id.uuidString != "00000000-0000-0000-0000-000000000000",
            (1...256).contains(name.utf8.count),
            name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
                && !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
            (0..<1000).contains(position), blockedScripts.count <= 10000,
            httpSites.count <= 256, httpSites.allSatisfy({ HTTPDestination.valid(WebAddress.current($0)) }),
            autoplaySites.count <= 256,
            autoplaySites.allSatisfy({ site in
                guard let url = URL(string: "https://" + site, encodingInvalidCharacters: false),
                    let address = WebAddress(url)
                else { return false }
                return address.authority == site && !site.hasSuffix(":443")
            }),
            downloadSites.count <= DownloadTrust.limit, downloadSites.allSatisfy(DownloadTrust.valid),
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
    ///   - tint: One validated sidebar accent.
    ///   - icon: A validated emoji or general-purpose symbol.
    ///   - blockedScripts: Authorities whose scripts are disabled.
    init(
        id: UUID, name: String, position: Int, tint: SpaceTint = .lagoon, icon: SpaceIcon? = nil,
        blockedScripts: Set<String> = []
    ) {
        self.id = id
        self.name = name
        self.position = position
        self.tint = tint
        self.icon = icon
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
        tint = try fields.decodeIfPresent(SpaceTint.self, forKey: .tint) ?? .lagoon
        icon = try fields.decodeIfPresent(SpaceIcon.self, forKey: .icon)
        if fields.contains(.autoplaySites) {
            var sites = try fields.nestedUnkeyedContainer(forKey: .autoplaySites)
            while !sites.isAtEnd {
                guard autoplaySites.count < 256, try autoplaySites.insert(sites.decode(String.self)).inserted else {
                    throw LocalStorage.Failure.invalid
                }
            }
        }
        if fields.contains(.downloadSites) {
            var sites = try fields.nestedUnkeyedContainer(forKey: .downloadSites)
            while !sites.isAtEnd {
                guard downloadSites.count < DownloadTrust.limit,
                    try downloadSites.insert(sites.decode(String.self)).inserted
                else { throw LocalStorage.Failure.invalid }
            }
        }
        if fields.contains(.httpSites) {
            var sites = try fields.nestedUnkeyedContainer(forKey: .httpSites)
            while !sites.isAtEnd {
                guard httpSites.count < 256, try httpSites.insert(sites.decode(String.self)).inserted else {
                    throw LocalStorage.Failure.invalid
                }
            }
        }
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
    /// Authenticated profile rules, including local HTTP exceptions, separate from WebKit storage.
    var payload: Data

    #if DEBUG
        /// Creates a plaintext legacy fixture solely for isolated migration tests.
        ///
        /// - Parameter details: The fixture's synthetic profile.
        /// - Throws: A validation or encoding error.
        init(_ details: SpaceDetails) throws {
            try details.validate()
            id = details.id
            payload = try JSONEncoder().encode(details)
            guard payload.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        }
    #endif

    /// Creates an authenticated local space record.
    ///
    /// - Parameters:
    ///   - details: Metadata from the user or a backup.
    ///   - key: The required, verified local database key.
    /// - Throws: Validation or encoding errors.
    init(_ details: SpaceDetails, key: StorageCipher) throws {
        try details.validate()
        id = details.id
        let data = try JSONEncoder().encode(details)
        guard data.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        payload = try key.seal(data, for: "space." + details.id.uuidString)
    }

    /// Decodes a space while checking its identity.
    ///
    /// - Parameter key: The verified installation key.
    /// - Returns: Validated metadata.
    /// - Throws: An error for malformed or inconsistent data.
    func read(key: StorageCipher) throws -> SpaceDetails {
        let data = try key.open(payload, for: "space." + id.uuidString, limit: Self.byteLimit)
        guard data.count <= Self.byteLimit else { throw LocalStorage.Failure.invalid }
        let details = try JSONDecoder().decode(SpaceDetails.self, from: data)
        try details.validate()
        guard details.id == id else { throw LocalStorage.Failure.invalid }
        return details
    }
}
