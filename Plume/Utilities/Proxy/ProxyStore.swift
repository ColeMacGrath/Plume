import AppKit

/// Persists and reads authenticated proxy configuration sets locally.
protocol ProxyStore: Sendable {
    /// Reads the saved configuration, or returns `nil` when none has been saved yet.
    ///
    /// - Returns: Validated configuration, or `nil` on first use.
    /// - Throws: Authentication, decryption, or validation failure so the caller fails closed.
    func load() async throws -> ProxyConfigurationSet?

    /// Authenticates and persists the complete proxy configuration replacement.
    ///
    /// - Parameter configuration: Validated configuration set.
    /// - Throws: Encoding, size, or storage errors.
    func save(_ configuration: ProxyConfigurationSet) async throws
}

/// Persists optional proxy authentication credentials separately in the Keychain.
protocol ProxyCredentialStore: Sendable {
    /// Reads credentials for an endpoint identifier, or `nil` if none exist.
    ///
    /// - Parameter id: Credential account identifier.
    /// - Returns: Stored username and password, or `nil`.
    func credential(for id: UUID) -> ProxyCredential?

    /// Stores or replaces credentials for an endpoint identifier.
    ///
    /// - Parameters:
    ///   - credential: Username and password to protect.
    ///   - id: Credential account identifier.
    /// - Throws: Keychain error if saving fails.
    func save(_ credential: ProxyCredential, for id: UUID) throws

    /// Deletes stored credentials for an endpoint identifier.
    ///
    /// - Parameter id: Credential account identifier.
    func remove(for id: UUID)

    /// Deletes every stored credential that no server uses.
    ///
    /// - Parameter ids: The credential identifiers to keep.
    func removeAll(except ids: Set<UUID>)
}

/// Encrypted local storage for proxy rules using Plume's verified AES-256-GCM installation key.
extension LocalStorage {
    /// The sealed policy preference observed by temporary assistant processes.
    nonisolated static var proxyKey: String { "proxy.policy.v1" }
    /// The process that turned on the kill switch and couldn’t save it, so assistant processes stop too.
    nonisolated static var unsavedStopKey: String { "proxy.unsavedStop" }

    /// Whether an open copy of Plume has an armed kill switch that it couldn’t save.
    nonisolated static var stoppedElsewhere: Bool {
        let process = UserDefaults.standard.integer(forKey: unsavedStopKey)
        guard process > 0, let id = pid_t(exactly: process) else { return false }
        return NSRunningApplication(processIdentifier: id)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }
    private static var maxProxyBytes: Int { 262_144 }

    /// Separates an absent preference from a corrupt or oversized sealed envelope.
    ///
    /// - Parameter value: Stored object from preferences.
    /// - Returns: Sealed bytes, or `nil` on first launch before any rule is saved.
    /// - Throws: ``LocalStorage/Failure/invalid`` for wrong type or out-of-range size.
    nonisolated static func proxyEnvelope(_ value: Any?) throws -> Data? {
        guard let value else { return nil }
        guard let bytes = value as? Data, (28...(maxProxyBytes + 28)).contains(bytes.count) else {
            throw Failure.invalid
        }
        return bytes
    }

    /// Reads and authenticates the saved proxy policy using the local Keychain cipher.
    ///
    /// A receipt in the Keychain tells whether these are the last saved rules. Without one the rules come from an
    /// earlier version of Plume, and get theirs now.
    ///
    /// - Returns: Decoded, validated configuration, or `nil` if never written.
    /// - Throws: Key, decryption, or validation failure, or ``LocalStorage/Failure/invalid`` when the rules were
    ///   deleted or replaced by older ones (caller must fail closed!).
    func proxyConfiguration() throws -> ProxyConfigurationSet? {
        let stored = try Self.proxyEnvelope(UserDefaults.standard.object(forKey: Self.proxyKey))
        let known = try DecisionReceipt.exists(Self.proxyKey)
        guard try !known || DecisionReceipt.matches(stored ?? Data(), key: Self.proxyKey) else { throw Failure.invalid }
        guard let bytes = stored else { return nil }
        let plaintext = try cipher().open(bytes, for: Self.proxyKey, limit: Self.maxProxyBytes)
        let decoded = try JSONDecoder().decode(ProxyConfigurationSet.self, from: plaintext)
        guard decoded.isValid else { throw Failure.invalid }
        // Another process may have saved newer rules while these were being read.
        if !known, UserDefaults.standard.data(forKey: Self.proxyKey) == bytes {
            try DecisionReceipt.record(bytes, key: Self.proxyKey)
        }
        return decoded
    }

    /// Seals and persists the complete validated proxy configuration.
    ///
    /// While the rules are being replaced, the old and the new ones both count as current, so a crash can’t lock
    /// the person out.
    ///
    /// - Parameter configuration: Validated configuration to protect.
    /// - Throws: ``LocalStorage/Failure/invalid`` if invalid or oversized, or a cipher or Keychain failure. The
    ///   earlier rules then stay in place.
    func saveProxyConfiguration(_ configuration: ProxyConfigurationSet) throws {
        guard configuration.isValid else { throw Failure.invalid }
        let data = try JSONEncoder().encode(configuration)
        guard data.count <= Self.maxProxyBytes else { throw Failure.invalid }
        let sealed = try cipher().seal(data, for: Self.proxyKey)
        let previous = UserDefaults.standard.object(forKey: Self.proxyKey)
        try DecisionReceipt.record(sealed, key: Self.proxyKey, replacing: previous as? Data ?? Data())
        UserDefaults.standard.set(sealed, forKey: Self.proxyKey)
        do {
            try DecisionReceipt.record(sealed, key: Self.proxyKey)
        } catch {
            UserDefaults.standard.set(previous, forKey: Self.proxyKey)
            throw error
        }
    }
}

/// Bridges ``LocalStorage`` into the ``ProxyStore`` protocol.
nonisolated struct LocalProxyStore: ProxyStore {
    private let storage: LocalStorage

    /// Creates an encrypted store backed by Plume's local storage actor.
    ///
    /// - Parameter storage: Verified storage actor.
    init(storage: LocalStorage) { self.storage = storage }

    func load() async throws -> ProxyConfigurationSet? {
        try await storage.proxyConfiguration()
    }

    func save(_ configuration: ProxyConfigurationSet) async throws {
        try await storage.saveProxyConfiguration(configuration)
    }
}

/// Stores proxy credentials in the local macOS Keychain without synchronization.
nonisolated struct KeychainProxyCredentials: ProxyCredentialStore {
    private let keychain: Keychain

    /// Creates a Keychain credential store scoped to the current bundle.
    ///
    /// - Parameter service: Distinct Keychain service name.
    init(service: String = (Bundle.main.bundleIdentifier ?? "Plume") + ".proxy-credentials") {
        keychain = Keychain(service: service)
    }

    func credential(for id: UUID) -> ProxyCredential? {
        guard let data = try? keychain.read(id.uuidString),
            let payload = try? JSONDecoder().decode(StoredSecret.self, from: data)
        else { return nil }
        return ProxyCredential(username: payload.username, password: payload.password)
    }

    func save(_ credential: ProxyCredential, for id: UUID) throws {
        try keychain.write(
            JSONEncoder().encode(StoredSecret(username: credential.username, password: credential.password)),
            for: id.uuidString)
    }

    // An item that stays behind goes with the next launch, which keeps only what the rules name.
    func remove(for id: UUID) { try? keychain.remove(id.uuidString) }

    func removeAll(except ids: Set<UUID>) {
        for account in (try? keychain.accounts()) ?? [] {
            if let id = UUID(uuidString: account), !ids.contains(id) { remove(for: id) }
        }
    }

    private struct StoredSecret: Codable {
        let username: String
        let password: String
    }
}

/// Memory-only credential store used in Debug builds and offline tests.
actor MemoryProxyCredentials {
    private var secrets: [UUID: ProxyCredential] = [:]

    /// Saves credentials in memory only.
    func set(_ credential: ProxyCredential?, for id: UUID) {
        secrets[id] = credential
    }

    /// Reads credentials from memory.
    func get(for id: UUID) -> ProxyCredential? {
        secrets[id]
    }
}
