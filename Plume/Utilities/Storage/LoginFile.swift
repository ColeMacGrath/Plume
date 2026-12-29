import CryptoKit
import Foundation

/// A saved login without its password.
nonisolated struct SavedLogin: Identifiable, Equatable, Sendable {
    /// The record, which stays the same when the password changes.
    let id: UUID
    /// The exact HTTPS authority it belongs to.
    let site: String
    /// The name typed on that site, which can be empty.
    let name: String
}

/// One space's sealed logins on disk.
///
/// The outer layer uses the installation's AES-256-GCM key, so names and sites aren't readable in the file. Each
/// password has a second layer under ``LoginKeys``, so reading the file with that key still reveals none.
actor LoginFile {
    /// What the main actor may show without opening a password.
    struct Contents: Sendable {
        var logins: [SavedLogin] = []
        var passkeys: [SavedPasskey] = []
        var never: Set<String> = []
        var offers = true
    }

    private struct Entry: Codable {
        let id: UUID
        let site: String
        let name: String
        var encapsulated: Data
        var password: Data
    }

    private struct KeyEntry: Codable {
        let passkey: SavedPasskey
        let encapsulated: Data
        let key: Data
    }

    private struct Document: Codable {
        var handle: Data?
        var publicKey: Data?
        var never: [String] = []
        var offers = true
        var entries: [Entry] = []
        var passkeys: [KeyEntry] = []
    }

    /// The most logins one space keeps.
    static let limit = 2000
    /// The most sites one space keeps out of the offers to save.
    static let refusals = 10_000
    /// The longest name or password, in bytes.
    static let longest = 1024
    private static let largest = 16 * 1024 * 1024

    private let space: UUID
    private let location: URL?
    private let cipher: StorageCipher?
    private let keys: any LoginKeys
    private var document: Document?

    /// Creates an unopened file.
    ///
    /// - Parameters:
    ///   - space: The ordinary space that owns the logins.
    ///   - directory: The folder for the file, or nil to keep everything in memory.
    ///   - cipher: The installation's verified key.
    ///   - keys: The pair that seals passwords.
    init(space: UUID, directory: URL?, cipher: StorageCipher?, keys: any LoginKeys) {
        self.space = space
        location = directory?.appending(path: space.uuidString + ".logins")
        self.cipher = cipher
        self.keys = keys
    }

    private var purpose: String { "logins.v1." + space.uuidString }
    /// Names the receipt of the space's key pair.
    private var receipt: String { "logins.key." + space.uuidString }

    private func label(_ entry: UUID, _ site: String, _ name: String) -> Data {
        // Lengths keep one field from running into the next.
        Data("Plume.login.1|\(space.uuidString)|\(entry.uuidString)|\(site.utf8.count)|\(site)|\(name)".utf8)
    }

    private func load() throws -> Document {
        if let document { return document }
        guard let location else { return Document() }
        let sealed: Data
        do {
            sealed = try Data(contentsOf: location, options: .mappedIfSafe)
        } catch CocoaError.fileReadNoSuchFile {
            // Only a missing file means that nothing was ever saved. Any other error keeps what is there.
            return Document()
        }
        guard let cipher else { throw LocalStorage.Failure.keyUnavailable }
        // An unreadable file stays in place. Replacing it would destroy every saved password.
        let clear = try cipher.open(sealed, for: purpose, limit: Self.largest)
        let found = try PropertyListDecoder().decode(Document.self, from: clear)
        guard found.entries.count <= Self.limit, found.passkeys.count <= Self.limit,
            found.never.count <= Self.refusals
        else {
            throw LocalStorage.Failure.invalid
        }
        document = found
        return found
    }

    private func store(_ changed: Document) throws {
        if let location {
            guard let cipher else { throw LocalStorage.Failure.keyUnavailable }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let sealed = try cipher.seal(encoder.encode(changed), for: purpose)
            guard sealed.count <= Self.largest else { throw LocalStorage.Failure.invalid }
            let folder = location.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Self.replace(location, with: sealed)
        }
        document = changed
    }

    /// Puts a complete new file in place that was never readable by another account.
    private static func replace(_ file: URL, with data: Data) throws {
        let staging = file.deletingLastPathComponent().appending(path: UUID().uuidString)
        let fd = unsafe Darwin.open(
            staging.path(percentEncoded: false), O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            guard unsafe rename(staging.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            _ = unsafe unlink(staging.path(percentEncoded: false))
            throw error
        }
    }

    private func describe(_ document: Document) -> Contents {
        Contents(
            logins: document.entries.map { SavedLogin(id: $0.id, site: $0.site, name: $0.name) },
            passkeys: document.passkeys.map(\.passkey), never: Set(document.never), offers: document.offers)
    }

    /// Opens the file without opening any password.
    ///
    /// - Returns: The saved names and choices.
    /// - Throws: An error for a file this installation can't read.
    func contents() throws -> Contents { describe(try load()) }

    /// Seals a password, replacing the one with the same site and name.
    ///
    /// - Parameters:
    ///   - password: The password, which only stays in memory during this call.
    ///   - name: The name on the site.
    ///   - site: The exact HTTPS authority.
    /// - Returns: The new contents.
    /// - Throws: An error for unusable text, a full file, a changed key or missing protection. Nothing changes then.
    func save(_ password: String, name: String, site: String) throws -> Contents {
        guard !password.isEmpty, password.utf8.count <= Self.longest, name.utf8.count <= Self.longest,
            !site.isEmpty, site.utf8.count <= 300
        else { throw LocalStorage.Failure.invalid }
        var changed = try load()
        let old = changed.entries.firstIndex { $0.site == site && $0.name == name }
        guard old != nil || changed.entries.count < Self.limit else { throw LocalStorage.Failure.invalid }
        let id = old.map { changed.entries[$0].id } ?? UUID()
        let (encapsulated, sealed) = try seal(Data(password.utf8), label: label(id, site, name), in: &changed)
        let entry = Entry(id: id, site: site, name: name, encapsulated: encapsulated, password: sealed)
        if let old { changed.entries[old] = entry } else { changed.entries.append(entry) }
        // An offer never appears on a refused site, so saving there must not end a refusal by itself.
        try store(changed)
        return describe(changed)
    }

    /// Returns the public half to seal with, creating the space's key pair the first time.
    ///
    /// Whoever can write this file could name a pair of their own and read everything saved from then on. The public
    /// half therefore comes from the private one, and the private one must be the last that Plume created.
    private func publicKey(in document: inout Document) throws -> Data {
        guard let handle = document.handle else {
            guard document.entries.isEmpty, document.passkeys.isEmpty else { throw LocalStorage.Failure.invalid }
            let pair = try keys.create()
            document.handle = pair.handle
            document.publicKey = pair.publicKey
            if location != nil { try DecisionReceipt.record(pair.handle, key: receipt) }
            return pair.publicKey
        }
        if location != nil {
            if try DecisionReceipt.exists(receipt) {
                guard try DecisionReceipt.matches(handle, key: receipt) else { throw LocalStorage.Failure.invalid }
            } else {
                // A pair from before Plume kept receipts gets its own now.
                try DecisionReceipt.record(handle, key: receipt)
            }
        }
        let raw = try keys.publicKey(of: handle)
        guard raw == document.publicKey else { throw LocalStorage.Failure.invalid }
        return raw
    }

    /// Seals one secret for the space's key pair.
    private func seal(_ clear: Data, label: Data, in document: inout Document) throws -> (Data, Data) {
        let raw = try publicKey(in: &document)
        let fresh = try MLKEM768.PublicKey(rawRepresentation: raw).encapsulate()
        let box = try AES.GCM.seal(
            clear, using: Self.key(fresh.sharedSecret, fresh.encapsulated), authenticating: label)
        guard let sealed = box.combined else { throw LocalStorage.Failure.invalid }
        return (fresh.encapsulated, sealed)
    }

    private func open(_ sealed: Data, _ encapsulated: Data, label: Data, reason: String) async throws -> Data {
        guard let handle = try load().handle else { throw LocalStorage.Failure.invalid }
        let secret = try await keys.open(encapsulated, handle: handle, reason: reason)
        return try AES.GCM.open(
            AES.GCM.SealedBox(combined: sealed), using: Self.key(secret, encapsulated), authenticating: label)
    }

    private static func key(_ secret: SymmetricKey, _ encapsulated: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: secret, salt: encapsulated, info: Data("Plume.login.password.1".utf8),
            outputByteCount: 32)
    }

    /// Opens one password after the person agrees.
    ///
    /// - Parameters:
    ///   - id: The login the person picked.
    ///   - reason: What the system panel says the password is for.
    /// - Returns: The password.
    /// - Throws: An error after a refusal, for a changed record, or for another Mac's key.
    func password(for id: UUID, reason: String) async throws -> String {
        let opened = try load()
        guard let entry = opened.entries.first(where: { $0.id == id }) else { throw LocalStorage.Failure.invalid }
        let clear = try await open(
            entry.password, entry.encapsulated, label: label(entry.id, entry.site, entry.name), reason: reason)
        // The login can be replaced or removed while the system asks. The old answer counts for nothing then.
        guard try load().entries.contains(where: { $0.id == id && $0.password == entry.password }) else {
            throw LocalStorage.Failure.invalid
        }
        guard let password = String(data: clear, encoding: .utf8) else { throw LocalStorage.Failure.invalid }
        return password
    }

    /// Deletes one login.
    ///
    /// - Parameter id: The login to delete.
    /// - Returns: The new contents.
    /// - Throws: An error when the file can't be read or written.
    func remove(_ id: UUID) throws -> Contents {
        var changed = try load()
        changed.entries.removeAll { $0.id == id }
        try store(changed)
        return describe(changed)
    }

    // MARK: Passkeys

    private func label(_ passkey: SavedPasskey) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try Data("Plume.passkey.1|\(space.uuidString)|".utf8) + encoder.encode(passkey)
    }

    /// Seals a new passkey, replacing the one for the same account.
    ///
    /// - Parameters:
    ///   - passkey: What the site knows about it.
    ///   - key: The private key, which only stays in memory during this call.
    /// - Returns: The new contents.
    /// - Throws: An error for a full file or missing protection. Nothing changes then.
    func save(_ passkey: SavedPasskey, key: PasskeyKey) throws -> Contents {
        guard !passkey.site.isEmpty, passkey.site.utf8.count <= 300, passkey.name.utf8.count <= Self.longest,
            passkey.user.count <= 64
        else { throw LocalStorage.Failure.invalid }
        var changed = try load()
        changed.passkeys.removeAll { $0.passkey.site == passkey.site && $0.passkey.user == passkey.user }
        guard changed.passkeys.count < Self.limit else { throw LocalStorage.Failure.invalid }
        let (encapsulated, sealed) = try seal(key.representation, label: label(passkey), in: &changed)
        changed.passkeys.append(KeyEntry(passkey: passkey, encapsulated: encapsulated, key: sealed))
        try store(changed)
        return describe(changed)
    }

    /// Opens a passkey's private key after the person agrees.
    ///
    /// - Parameters:
    ///   - passkey: The passkey the person picked.
    ///   - reason: What the system panel says it is for.
    /// - Returns: The key.
    /// - Throws: An error after a refusal, for a changed record, or for another Mac's key.
    func key(for passkey: SavedPasskey, reason: String) async throws -> PasskeyKey {
        guard let entry = try load().passkeys.first(where: { $0.passkey == passkey }) else {
            throw LocalStorage.Failure.invalid
        }
        let clear = try await open(entry.key, entry.encapsulated, label: label(passkey), reason: reason)
        guard try load().passkeys.contains(where: { $0.passkey == passkey && $0.key == entry.key }) else {
            throw LocalStorage.Failure.invalid
        }
        return try PasskeyKey(clear, algorithm: passkey.algorithm)
    }

    /// Deletes one passkey.
    ///
    /// The site keeps its own half until the person removes it there.
    ///
    /// - Parameter passkey: The passkey to delete.
    /// - Returns: The new contents.
    /// - Throws: An error when the file can't be read or written.
    func remove(_ passkey: SavedPasskey) throws -> Contents {
        var changed = try load()
        changed.passkeys.removeAll { $0.passkey.id == passkey.id }
        try store(changed)
        return describe(changed)
    }

    /// Asks the Mac's owner to confirm, without opening anything.
    ///
    /// - Parameter reason: What the system panel says this is for.
    /// - Returns: False after a refusal.
    func verify(_ reason: String) async -> Bool { await keys.verify(reason) }

    /// Records whether to offer to save, everywhere or on one site.
    ///
    /// - Parameters:
    ///   - offers: The choice.
    ///   - site: One site, or nil for the whole space.
    /// - Returns: The new contents.
    /// - Throws: An error when the file can't be read or written, or has no room for another site.
    func offer(_ offers: Bool, on site: String?) throws -> Contents {
        var changed = try load()
        if let site {
            changed.never.removeAll { $0 == site }
            if !offers {
                guard changed.never.count < Self.refusals, site.utf8.count <= 300 else {
                    throw LocalStorage.Failure.invalid
                }
                changed.never.append(site)
            }
        } else {
            changed.offers = offers
        }
        try store(changed)
        return describe(changed)
    }

    /// Deletes the file, its key and every login.
    ///
    /// This also works for a file that can't be read.
    ///
    /// - Throws: An error when the file can't be deleted.
    func erase() throws {
        document = nil
        guard let location else { return }
        do { try FileManager.default.removeItem(at: location) } catch CocoaError.fileNoSuchFile {}
    }
}
