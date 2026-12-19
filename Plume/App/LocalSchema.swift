import Foundation
import SwiftData

/// The original tab-only store, including databases created without an explicit version.
nonisolated enum TabSchema: VersionedSchema {
    /// The schema version stored with this model set.
    static let versionIdentifier = Schema.Version(1, 0, 0)
    /// The complete set of models in this version.
    static var models: [any PersistentModel.Type] { [TabArchive.self] }
}

/// The first shared local schema.
nonisolated enum LocalSchema: VersionedSchema {
    /// The schema version stored with this model set.
    static let versionIdentifier = Schema.Version(2, 0, 0)
    /// The complete set of models in this version.
    static var models: [any PersistentModel.Type] {
        [TabArchive.self, SpaceArchive.self, LibraryBlock.self, RestoreRegistration.self]
    }
}

/// Adds a public key reference without changing the old record layouts.
nonisolated enum ProtectedSchema: VersionedSchema {
    /// The schema version stored with this model set.
    static let versionIdentifier = Schema.Version(3, 0, 0)
    /// The original records and the database key reference.
    static var models: [any PersistentModel.Type] { LocalSchema.models + [StorageIdentity.self] }
}

/// Preserves earlier databases before the first protected write.
nonisolated enum LocalMigration: SchemaMigrationPlan {
    /// Supported versions from oldest to newest.
    static var schemas: [any VersionedSchema.Type] { [TabSchema.self, LocalSchema.self, ProtectedSchema.self] }
    /// Ordered steps between adjacent versions.
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: TabSchema.self, toVersion: LocalSchema.self),
            .lightweight(fromVersion: LocalSchema.self, toVersion: ProtectedSchema.self),
        ]
    }
}

extension LocalStorage {
    /// A distinct Keychain service per app, keeping test and release keys separate.
    static var storageKeys: MacStorageKeys {
        MacStorageKeys(service: (Bundle.main.bundleIdentifier ?? "Plume") + ".local-storage")
    }

    /// Joins the ordinary store, schema migration and profile validation.
    ///
    /// - Parameters:
    ///   - temporary: Whether to ignore disk entirely.
    ///   - location: An isolated test location.
    ///   - initialSpace: The ordinary profile to register before reading tabs.
    ///   - acknowledge: Whether a later process already saw the registration in preferences.
    ///   - keys: Optional isolated key source for tests.
    init(
        temporary: Bool = false, location: URL? = nil, initialSpace: UUID? = nil, acknowledge: Bool = false,
        keys: (any StorageKeys)? = nil
    ) {
        let source: any StorageKeys
        #if DEBUG
            if temporary || location != nil { source = FakeStorageKeys() } else { source = Self.storageKeys }
        #else
            source = Self.storageKeys
        #endif
        self.init(
            keys: keys ?? source, initialOwner: initialSpace,
            open: {
                let schema = Schema(versionedSchema: ProtectedSchema.self)
                let config: ModelConfiguration
                if let location, !temporary {
                    config = ModelConfiguration("Tabs", schema: schema, url: location, cloudKitDatabase: .none)
                } else {
                    config = ModelConfiguration(
                        "Tabs", schema: schema, isStoredInMemoryOnly: temporary, cloudKitDatabase: .none)
                }
                let database = try ModelContainer(
                    for: schema, migrationPlan: LocalMigration.self, configurations: [config])
                if acknowledge { try RestoreRegistration.clear(in: ModelContext(database)) }
                return database
            },
            verifyOwner: { id, context in
                let query = FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id })
                guard try context.fetchCount(query) == 1 else { throw Failure.invalid }
            })
    }
}

extension LocalStorage {
    /// Opens the original key or converts a legacy store in one save before first use.
    ///
    /// - Returns: The cipher verified for this database.
    /// - Throws: A migration, Keychain or authentication error. Never retries with a different key.
    func cipher() throws -> StorageCipher {
        if let verifiedCipher { return verifiedCipher }
        let context = try context()
        var query = FetchDescriptor<StorageIdentity>()
        query.fetchLimit = 2
        let rows = try context.fetch(query)
        let key: StorageCipher
        let legacySpaces: [SpaceArchive]
        if let row = rows.first {
            guard rows.count == 1 else { throw Failure.invalid }
            key = try keys.existing(row.account)
            let version = try key.open(row.check, for: "identity", limit: 1)
            guard version.isEmpty || version == Data([1]) else { throw Failure.invalid }
            legacySpaces = version.isEmpty ? try verifiedLegacySpaces(in: context) : []
            if version.isEmpty { row.check = try key.seal(Data([1]), for: "identity") }
        } else {
            legacySpaces = try verifiedLegacySpaces(in: context)
            let windows = try context.fetch(FetchDescriptor<TabArchive>())
            let blocks = try context.fetch(FetchDescriptor<LibraryBlock>())
            for window in windows { _ = try SavedTabs.restore(window.payload) }
            for block in blocks {
                try Task.checkCancellation()
                _ = try block.entries(using: nil)
            }
            try Task.checkCancellation()
            key = try keys.create()
            for window in windows {
                window.payload = try key.seal(window.payload, for: "window." + window.window.uuidString)
            }
            for block in blocks {
                let replacement = try LibraryBlock(
                    space: block.space,
                    collection: block.kind == LibraryCollection.history.rawValue ? .history : .bookmarks,
                    position: block.position, entries: block.entries(using: nil))
                try replacement.protect(using: key)
                context.delete(block)
                context.insert(replacement)
            }
            context.insert(try StorageIdentity(key))
        }
        for record in legacySpaces {
            try Task.checkCancellation()
            record.payload = try key.seal(record.payload, for: "space." + record.id.uuidString)
        }
        if let initialOwner { try SpaceArchive.register(initialOwner, using: context, key: key) }
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
        verifiedCipher = key
        return key
    }

    private func verifiedLegacySpaces(in context: ModelContext) throws -> [SpaceArchive] {
        // These profiles predate HTTP exceptions. Validate before creating a Keychain item.
        let records = try context.fetch(FetchDescriptor<SpaceArchive>())
        for record in records {
            try Task.checkCancellation()
            let details = try record.read()
            guard details.httpSites.isEmpty, details.autoplaySites.isEmpty else { throw Failure.invalid }
        }
        return records
    }
}
