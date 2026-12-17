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

/// Adds storage for the library and spaces without rewriting existing window records.
nonisolated enum LocalMigration: SchemaMigrationPlan {
    /// Supported versions from oldest to newest.
    static var schemas: [any VersionedSchema.Type] { [TabSchema.self, LocalSchema.self] }
    /// Ordered steps between adjacent versions.
    static var stages: [MigrationStage] {
        [.lightweight(fromVersion: TabSchema.self, toVersion: LocalSchema.self)]
    }
}

extension LocalStorage {
    /// Joins the ordinary store, schema migration and profile validation.
    ///
    /// - Parameters:
    ///   - temporary: Whether to ignore disk entirely.
    ///   - location: An isolated test location.
    ///   - initialSpace: The ordinary profile to register before reading tabs.
    ///   - acknowledge: Whether a later process already saw the registration in preferences.
    init(temporary: Bool = false, location: URL? = nil, initialSpace: UUID? = nil, acknowledge: Bool = false) {
        self.init(
            open: {
                let schema = Schema(versionedSchema: LocalSchema.self)
                let config: ModelConfiguration
                if let location, !temporary {
                    config = ModelConfiguration("Tabs", schema: schema, url: location, cloudKitDatabase: .none)
                } else {
                    config = ModelConfiguration(
                        "Tabs", schema: schema, isStoredInMemoryOnly: temporary, cloudKitDatabase: .none)
                }
                let database = try ModelContainer(
                    for: schema, migrationPlan: LocalMigration.self, configurations: [config])
                if let initialSpace { try SpaceArchive.register(initialSpace, using: ModelContext(database)) }
                if acknowledge { try RestoreRegistration.clear(in: ModelContext(database)) }
                return database
            },
            verifyOwner: { id, context in
                let query = FetchDescriptor<SpaceArchive>(predicate: #Predicate { $0.id == id })
                guard try context.fetchCount(query) == 1 else { throw Failure.invalid }
            })
    }
}
