import Foundation
import SwiftData

/// Serializes storage for ordinary windows away from the main actor.
actor LocalStorage {
    /// Supplies the local key separately from the database.
    let keys: any StorageKeys
    /// Verified once on the storage actor, never persisted here.
    var verifiedCipher: StorageCipher?
    /// The profile to register only after the storage key is verified.
    let initialOwner: UUID?
    /// Clear completed recovery metadata only after verifying the store identity.
    let acknowledgeOnOpen: Bool
    /// Receives only a change signal from an ordinary store after opt-in.
    var syncChanged: (@Sendable () -> Void)?

    /// Installs a change handler without exposing library or tab contents.
    func observeChanges(_ changed: @escaping @Sendable () -> Void) { syncChanged = changed }

    private var container: ModelContainer?
    private let open: @Sendable () throws -> ModelContainer
    /// Checks that a data owner exists in the current database.
    let verifyOwner: @Sendable (UUID, ModelContext) throws -> Void

    /// Creates a lazy writer using the configuration supplied by the app.
    ///
    /// - Parameters:
    ///   - keys: The key source, kept independent of the database.
    ///   - initialOwner: A first ordinary space when opening this store.
    ///   - acknowledge: Whether launch already saw the restored preferences.
    ///   - open: Builds the persistent container on first use.
    ///   - verifyOwner: Validates a reference before accepting dependent records.
    init(
        keys: any StorageKeys, initialOwner: UUID? = nil, acknowledge: Bool = false,
        open: @escaping @Sendable () throws -> ModelContainer,
        verifyOwner: @escaping @Sendable (UUID, ModelContext) throws -> Void
    ) {
        self.initialOwner = initialOwner
        acknowledgeOnOpen = acknowledge
        self.keys = keys
        self.open = open
        self.verifyOwner = verifyOwner
    }

    /// Opens a short-lived context confined to this actor.
    ///
    /// - Returns: A fresh context with no unsaved changes.
    /// - Throws: Configuration, migration or storage errors.
    func context() throws -> ModelContext {
        if let container { return ModelContext(container) }
        let database = try open()
        container = database
        return ModelContext(database)
    }

    /// A rejected local operation.
    enum Failure: Error, Equatable {
        /// Invalid, unsupported or oversized content.
        case invalid
        /// The local key cannot be created or read.
        case keyUnavailable
        /// A backup may only initialize an empty store.
        case occupied
        /// A private session cannot open the database.
        case privateSession
    }
}
