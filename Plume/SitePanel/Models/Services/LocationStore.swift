import CryptoKit
import Foundation

/// A space's local grants indexed by a digest of the HTTPS authority.
protocol LocationStore: Sendable {
    /// Reads the bounded list when a site first asks for location.
    ///
    /// - Returns: The saved grants or an empty dictionary for a new profile.
    /// - Throws: A file or decoding error if the list cannot be trusted.
    func read() async throws -> [String: LocationGrant]

    /// Replaces the saved choices in one write.
    ///
    /// - Parameter grants: The complete set of persistent grants.
    /// - Throws: A size, encoding or file error if the write fails.
    func save(_ grants: [String: LocationGrant]) async throws
}

/// A sandbox file separate from history, backups and the website data store.
actor LocalLocationStore: LocationStore {
    private let file: URL
    private let space: UUID

    private let protect: @Sendable (Data) async throws -> Data
    private let verify: @Sendable (Data) async throws -> Data
    private let prefix = Data("Plume.Location.1.".utf8)

    /// Creates a grant store protected by the current installation's verified key.
    ///
    /// - Parameters:
    ///   - space: The current ordinary profile.
    ///   - storage: The actor that owns the verified encryption key.
    init(space: UUID, storage: LocalStorage) {
        self.space = space
        file = URL.applicationSupportDirectory.appending(path: "Location-\(space.uuidString).json")
        protect = { try await storage.protectGrants($0, in: space) }
        verify = { try await storage.openGrants($0, in: space) }
    }

    #if DEBUG
        /// Creates a disposable fixture that never uses the user’s Keychain.
        ///
        /// - Parameters:
        ///   - space: A synthetic profile identity.
        ///   - directory: The fixture's temporary location.
        init(space: UUID, directory: URL) {
            self.space = space
            file = directory.appending(path: "Location-\(space.uuidString).json")
            let purpose = "location." + space.uuidString
            protect = { try FakeStorageKeys().existing(space).seal($0, for: purpose) }
            verify = { try FakeStorageKeys().existing(space).open($0, for: purpose, limit: 262144) }
        }
    #endif

    private nonisolated struct Record: Codable {
        let space: UUID
        let grants: [String: LocationGrant]
    }

    func read() async throws -> [String: LocationGrant] {
        let descriptor = unsafe open(file.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor < 0 && errno == ENOENT { return [:] }
        guard descriptor >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard unsafe fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_uid == getuid(), info.st_nlink == 1
        else { throw CocoaError(.fileReadCorruptFile) }
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 262145), data.count <= 262144 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // A valid old JSON file can never grant permission. Ask again on the next request.
        if data.first == 0x7b, let legacy = try? JSONDecoder().decode(Record.self, from: data),
            legacy.space == space, legacy.grants.count <= 1024
        {
            return [:]
        }
        guard data.starts(with: prefix),
            let clear = try? await verify(Data(data.dropFirst(prefix.count)))
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let record = try JSONDecoder().decode(Record.self, from: clear)
        guard record.space == space, record.grants.count <= 1024,
            record.grants.keys.allSatisfy({ Data(base64Encoded: $0)?.count == 32 })
        else { throw CocoaError(.fileReadCorruptFile) }
        guard try DecisionReceipt.matches(data, key: "location." + space.uuidString) else { return [:] }
        return record.grants
    }

    func save(_ grants: [String: LocationGrant]) async throws {
        guard grants.count <= 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        guard grants.keys.allSatisfy({ Data(base64Encoded: $0)?.count == 32 }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let clear = try JSONEncoder().encode(Record(space: space, grants: grants))
        let encrypted = try await protect(clear)
        let data = prefix + encrypted
        guard data.count <= 262144 else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staging = file.deletingLastPathComponent().appending(path: UUID().uuidString)
        let descriptor = unsafe open(
            staging.path(percentEncoded: false), O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC | O_WRONLY, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: staging) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        try DecisionReceipt.record(data, key: "location." + space.uuidString)
        guard unsafe rename(staging.path(percentEncoded: false), file.path(percentEncoded: false)) == 0
        else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Deletes the list of a space that is going away.
    ///
    /// - Throws: A file error when the list is still there.
    func erase() throws {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile { return }
    }

    /// Derives a lookup key without storing the site's name in clear text.
    ///
    /// A digest is guessable given a candidate site and the space identity.
    ///
    /// - Parameters:
    ///   - site: A normalized HTTPS authority.
    ///   - space: The ordinary profile identifier.
    /// - Returns: A base64 representation of the scoped SHA-256 digest.
    nonisolated static func key(_ site: String, space: UUID) -> String {
        Data(SHA256.hash(data: Data((space.uuidString + "|" + site).utf8))).base64EncodedString()
    }
}

extension LocalStorage {
    /// Seals the location decisions under their own purpose and space.
    ///
    /// - Parameters:
    ///   - record: A bounded, encoded grant list.
    ///   - id: The owning ordinary space.
    /// - Returns: The authenticated ciphertext.
    /// - Throws: A key or sealing error.
    func protectGrants(_ record: Data, in id: UUID) throws -> Data {
        try cipher().seal(record, for: "location." + id.uuidString)
    }

    /// Opens a location record for one ordinary space.
    ///
    /// - Parameters:
    ///   - record: A bounded ciphertext with its nonce and tag.
    ///   - id: The expected space.
    /// - Returns: The authenticated encoded decisions.
    /// - Throws: A key, size or authentication error.
    func openGrants(_ record: Data, in id: UUID) throws -> Data {
        try cipher().open(record, for: "location." + id.uuidString, limit: 262144)
    }
}
