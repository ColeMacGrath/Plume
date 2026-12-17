import Foundation
import SwiftData

/// Serializes storage for ordinary windows away from the main actor.
actor LocalStorage {
    private var container: ModelContainer?
    private let open: @Sendable () throws -> ModelContainer
    /// Checks that a data owner exists in the current database.
    let verifyOwner: @Sendable (UUID, ModelContext) throws -> Void

    /// Creates a lazy writer using the configuration supplied by the app.
    ///
    /// - Parameters:
    ///   - open: Builds the persistent container on first use.
    ///   - verifyOwner: Validates a reference before accepting dependent records.
    init(
        open: @escaping @Sendable () throws -> ModelContainer,
        verifyOwner: @escaping @Sendable (UUID, ModelContext) throws -> Void
    ) {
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
        /// A backup may only initialize an empty store.
        case occupied
        /// A private session cannot open the database.
        case privateSession
    }
}
