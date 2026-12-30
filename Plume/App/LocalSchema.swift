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

/// Recognizes pre-encryption schemas only to stop before SwiftData edits their records.
nonisolated enum LocalMigration: SchemaMigrationPlan {
    /// Recognized layouts, from oldest to newest.
    static var schemas: [any VersionedSchema.Type] { [TabSchema.self, LocalSchema.self, ProtectedSchema.self] }
    /// Ordered steps between adjacent versions.
    static var stages: [MigrationStage] {
        [
            .custom(
                fromVersion: TabSchema.self, toVersion: LocalSchema.self,
                willMigrate: { _ in throw LocalStorage.Failure.invalid }, didMigrate: nil),
            .custom(
                fromVersion: LocalSchema.self, toVersion: ProtectedSchema.self,
                willMigrate: { _ in throw LocalStorage.Failure.invalid }, didMigrate: nil),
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
            keys: keys ?? source, initialOwner: initialSpace, acknowledge: acknowledge,
            isInstallation: !temporary && location == nil,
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
                return database
            },
            verifyOwner: { id, context in
                let query = FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id })
                guard try context.fetchCount(query) == 1 else { throw Failure.invalid }
            })
    }
}

extension LocalStorage {
    /// Requires an authenticated identity unless every application table is empty.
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
        var isNew = false
        if let row = rows.first {
            guard rows.count == 1 else { throw Failure.invalid }
            key = try keys.existing(row.account)
            guard try key.open(row.check, for: "identity", limit: 1) == Data([1]) else { throw Failure.invalid }
        } else {
            guard try context.fetchCount(FetchDescriptor<SpaceArchive>()) == 0,
                try context.fetchCount(FetchDescriptor<TabArchive>()) == 0,
                try context.fetchCount(FetchDescriptor<LibraryBlock>()) == 0,
                try context.fetchCount(FetchDescriptor<RestoreRegistration>()) == 0
            else { throw Failure.invalid }
            try Task.checkCancellation()
            key = try keys.create()
            context.insert(try StorageIdentity(key))
            isNew = true
        }
        if acknowledgeOnOpen {
            for row in try context.fetch(FetchDescriptor<RestoreRegistration>()) { context.delete(row) }
        }
        if let initialOwner { try SpaceArchive.register(initialOwner, using: context, key: key) }
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
        verifiedCipher = key
        if isNew, isInstallation { Self.retireForeignRecords(in: .standard) }
        return key
    }

    /// Forgets sealed preferences that arrived without their key, such as in the backup of an earlier iPhone.
    ///
    /// This runs only after an empty database got a new random key, so nothing sealed before can ever be opened again.
    /// Sync then starts as on any new device, where it only adds items, and brings back the rules for spaces. Choices
    /// that protect something, such as proxy rules, stay and keep their safe position.
    ///
    /// - Parameters:
    ///   - defaults: The preferences of this installation.
    ///   - environments: The sync histories to forget.
    nonisolated static func retireForeignRecords(
        in defaults: UserDefaults, environments: [SyncEnvironment] = [.development, .production]
    ) {
        defaults.removeObject(forKey: linkKey)
        defaults.removeObject(forKey: SyncEnvironment.legacyKey)
        for environment in environments {
            // If the Keychain refuses, sync pauses with its own message, and turning it on again starts over.
            do { try DurableRecord.remove(environment.checkpointKey, in: defaults) } catch { continue }
            defaults.removeObject(forKey: environment.dateKey)
        }
    }
}
