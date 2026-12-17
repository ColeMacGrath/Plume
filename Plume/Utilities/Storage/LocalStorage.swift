import Foundation
import SwiftData

/// Serializes storage for ordinary windows away from the main actor.
actor LocalStorage {
    /// Supplies the local key separately from the database.
    let keys: any StorageKeys
    /// Verified once on the storage actor, never persisted here.
    var verifiedCipher: StorageCipher?
    private var container: ModelContainer?
    private let open: @Sendable () throws -> ModelContainer
    /// Checks that a data owner exists in the current database.
    let verifyOwner: @Sendable (UUID, ModelContext) throws -> Void

    /// Creates a lazy writer using the configuration supplied by the app.
    ///
    /// - Parameters:
    ///   - keys: The key source, kept independent of the database.
    ///   - open: Builds the persistent container on first use.
    ///   - verifyOwner: Validates a reference before accepting dependent records.
    init(
        keys: any StorageKeys,
        open: @escaping @Sendable () throws -> ModelContainer,
        verifyOwner: @escaping @Sendable (UUID, ModelContext) throws -> Void
    ) {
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
