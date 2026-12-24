import Foundation

/// Google’s list of certificates that Chromium must refuse, such as revoked ones.
///
/// It arrives as a signed Chrome component. ``ChromePackage`` checks both signatures before anything is read.
nonisolated struct SecurityList: Sendable {
    /// The component’s name in Chromium’s own updater.
    ///
    /// It is the start of the SHA-256 of Google’s signing key for these lists, so no other key can sign one.
    static let id = "hfnkpimlhhgieaddgfemjhofmfblmnib"
    /// The largest package Plume downloads.
    ///
    /// In late 2026 one was about 40 KB.
    static let limit = 4 << 20

    /// The package’s version, which only grows.
    let version: String
    /// The list in the format that Chromium reads.
    let bytes: Data

    /// Checks a whole package and takes the list out of it.
    ///
    /// Call it off the main actor.
    ///
    /// - Parameters:
    ///   - package: Untrusted bytes from the network or the disk.
    ///   - id: The required component. Tests supply their own.
    ///   - publisher: The required store key. Tests supply their own.
    /// - Throws: When a signature, the archive or the list isn’t valid.
    init(_ package: Data, id: String = Self.id, publisher: Data = ChromePackage.store) throws {
        guard package.count <= Self.limit else { throw ChromePackage.Failure.malformed }
        let archive = try ChromeArchive(ChromePackage(package, expected: id, publisher: publisher).archive)
        struct Manifest: Decodable { let version: String }
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: archive.contents(of: "manifest.json", limit: 65_536))
        guard manifest.version.wholeMatch(of: /[0-9]{1,9}(\.[0-9]{1,9}){0,3}/) != nil else {
            throw ChromePackage.Failure.malformed
        }
        let bytes = try archive.contents(of: "crl-set", limit: Self.limit)
        // The list opens with the length of its JSON header. Chromium ignores a kind it doesn’t know without saying so.
        struct Header: Decodable {
            let version: Int
            let kind: String
            enum CodingKeys: String, CodingKey {
                case version = "Version"
                case kind = "ContentType"
            }
        }
        let length = bytes.prefix(2).reversed().reduce(0) { $0 << 8 | Int($1) }
        guard bytes.count >= 2 + length,
            let header = try? JSONDecoder().decode(Header.self, from: bytes.dropFirst(2).prefix(length)),
            header.version == 0, header.kind == "CRLSet"
        else { throw ChromePackage.Failure.malformed }
        version = manifest.version
        self.bytes = bytes
    }

    /// Whether this list replaces another one.
    ///
    /// - Parameter other: The version in use, or nil without one.
    /// - Returns: False for the same or an older version, so an old signed package can’t bring back a bad certificate.
    func isNewer(than other: String?) -> Bool {
        guard let other else { return true }
        return version.compare(other, options: .numeric) == .orderedDescending
    }
}
