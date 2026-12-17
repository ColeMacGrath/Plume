import Foundation
import SwiftData

/// A local copy of ordinary data with no WebKit state or permission grants.
nonisolated struct LocalBackup: Codable {
    /// The maximum size accepted for the offline exchange file.
    static let limit = 128 * 1024 * 1024
    private static let prefix = Data("Plume2.".utf8)

    /// Encrypts the entire archive, including window and profile metadata.
    ///
    /// - Parameters:
    ///   - data: The encoded, validated backup.
    ///   - key: The source database key.
    /// - Returns: A version marker, public key reference and authenticated archive.
    /// - Throws: A size or encryption error.
    static func seal(_ data: Data, using key: StorageCipher) throws -> Data {
        guard data.count <= limit - prefix.count - 36 - 28 else { throw LocalStorage.Failure.invalid }
        return try prefix + Data(key.account.uuidString.utf8) + key.seal(data, for: "backup.2")
    }

    /// Verifies an encrypted backup or passes original version-one JSON to the legacy validator.
    ///
    /// - Parameters:
    ///   - data: The complete file.
    ///   - keys: The source of local keys.
    /// - Returns: Bounded JSON that still needs field validation.
    /// - Throws: An error for missing keys, invalid headers or authentication failure.
    static func open(_ data: Data, using keys: any StorageKeys) throws -> Data {
        guard data.count <= limit else { throw LocalStorage.Failure.invalid }
        if data.first == 0x7B { return data }
        let name = String(decoding: data.dropFirst(prefix.count).prefix(36), as: UTF8.self)
        guard data.starts(with: prefix), let id = UUID(uuidString: name), id.uuidString == name,
            data.count >= prefix.count + 36 + 28
        else { throw LocalStorage.Failure.invalid }
        let key = try keys.existing(id)
        return try key.open(data.dropFirst(prefix.count + 36), for: "backup.2", limit: limit)
    }

    /// A window's saved tabs, independent of any live page.
    struct Window: Codable {
        /// The registry key.
        let id: UUID
        /// The encoded tab archive.
        let tabs: Data
    }

    /// One collection within an ordinary space.
    struct Group: Codable {
        /// The owning space identifier.
        let space: UUID
        /// Whether the records are visits or bookmarks.
        let collection: LibraryCollection
        /// Records in original insertion order.
        let entries: [LibraryEntry]
    }

    /// The profile that owns the window registry, if registered.
    var initial: UUID?
    /// The exchange format version, separate from the SwiftData schema version.
    var version = 1
    /// Local space metadata and restrictions.
    var spaces: [SpaceDetails]
    /// Windows eligible to be reopened.
    var windows: [Window]
    /// Collections owned by the included spaces.
    var groups: [Group]

    /// Rejects broken references, duplicates and unsafe values before any writes.
    ///
    /// - Throws: A validation or decoding error.
    func validate() throws {
        let owners = Set(spaces.map(\.id))
        guard version == 1, owners.count == spaces.count, spaces.count <= 1000,
            windows.count <= 1000, Set(windows.map(\.id)).count == windows.count,
            groups.count <= owners.count * 2
        else { throw LocalStorage.Failure.invalid }
        if let initial, !owners.contains(initial) { throw LocalStorage.Failure.invalid }
        for space in spaces { try space.validate() }
        for window in windows { _ = try SavedTabs.restore(window.tabs) }
        var seen = Set<String>()
        for group in groups {
            guard owners.contains(group.space),
                seen.insert(group.space.uuidString + String(group.collection.rawValue)).inserted
            else { throw LocalStorage.Failure.invalid }
            guard Set(group.entries.map(\.id)).count == group.entries.count else { throw LocalStorage.Failure.invalid }
            for entry in group.entries { try entry.validate() }
        }
    }
}

/// Window and profile identities saved atomically with a restored database.
@Model nonisolated final class RestoreRegistration {
    /// The initial website profile allocated locally.
    var profile: UUID
    /// The original order of the restored window identifiers.
    var windows: Data

    /// Retires recovery information after both preferences persisted.
    ///
    /// - Parameter context: A fresh context on the storage actor.
    /// - Throws: A storage error.
    static func clear(in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<RestoreRegistration>()) { context.delete(row) }
        if context.hasChanges { try context.save() }
    }

    /// Creates a recovery record for the next launch.
    ///
    /// - Parameters:
    ///   - profile: The new local profile.
    ///   - windows: Restorable window identities.
    /// - Throws: An encoding error.
    init(profile: UUID, windows: [UUID]) throws {
        self.profile = profile
        self.windows = try JSONEncoder().encode(windows)
    }
}

extension LocalStorage {
    /// Reads a committed restore when a command stopped before publishing its preferences.
    ///
    /// - Returns: The restored identifiers or nil if there is no outstanding restore.
    /// - Throws: A storage or validation error.
    func registration() throws -> (windows: [UUID], profile: UUID)? {
        let context = try context()
        let rows = try context.fetch(FetchDescriptor<RestoreRegistration>())
        guard let row = rows.first else { return nil }
        guard rows.count == 1, row.windows.count <= 40000 else { throw Failure.invalid }
        try verifyOwner(row.profile, context)
        let windows = try JSONDecoder().decode([UUID].self, from: row.windows)
        guard windows.count <= 1000, Set(windows).count == windows.count else { throw Failure.invalid }
        return (windows, row.profile)
    }

    /// Retires recovery information after a later launch observed both preferences.
    ///
    /// - Throws: A storage error.
    func acknowledgeRegistration() throws {
        try RestoreRegistration.clear(in: context())
    }

    /// Exports the selected registry and all local collections without opening a website.
    ///
    /// - Parameters:
    ///   - windows: Window identities from the registry, excluding pending deletions.
    ///   - initial: The ordinary profile associated with these windows.
    /// - Returns: A bounded encoded backup.
    /// - Throws: Storage, encoding or validation errors.
    func exportBackup(windows: [UUID], initial: UUID? = nil) throws -> Data {
        let context = try context()
        let key = try cipher()
        if let initial { try SpaceArchive.register(initial, using: context) }
        let spaces = try spaces()
        var saved = LocalBackup(initial: initial, spaces: spaces, windows: [], groups: [])
        var remaining = LocalBackup.limit
        for id in windows {
            if let session = try load(id) {
                let tabs = try JSONEncoder().encode(SavedTabs(session))
                guard tabs.count <= remaining else { throw Failure.invalid }
                remaining -= tabs.count
                saved.windows.append(.init(id: id, tabs: tabs))
            }
        }
        for space in spaces {
            for collection in [LibraryCollection.history, .bookmarks] {
                let id = space.id
                let kind = collection.rawValue
                var query = FetchDescriptor<LibraryBlock>(
                    predicate: #Predicate { $0.space == id && $0.kind == kind },
                    sortBy: [SortDescriptor(\.position)])
                query.includePendingChanges = false
                var entries: [LibraryEntry] = []
                for block in try context.fetch(query, batchSize: 4) {
                    try Task.checkCancellation()
                    guard block.payload.count <= remaining else { throw Failure.invalid }
                    remaining -= block.payload.count
                    entries.append(contentsOf: try block.entries(using: key))
                }
                if !entries.isEmpty {
                    saved.groups.append(.init(space: id, collection: collection, entries: entries))
                }
            }
        }
        try saved.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = try encoder.encode(saved)
        return try LocalBackup.seal(data, using: key)
    }

    /// Restores validated data into empty storage in one save.
    ///
    /// - Parameter data: The untrusted backup.
    /// - Returns: Restored windows and the new profile for the first browser launch.
    /// - Throws: A validation or storage error without replacing any existing records.
    func restoreBackup(_ data: Data) throws -> (windows: [UUID], initial: UUID?) {
        let backup = try BackupCommand.freshProfiles(from: LocalBackup.open(data, using: keys))
        let context = try context()
        guard try context.fetchCount(FetchDescriptor<RestoreRegistration>()) == 0,
            try context.fetchCount(FetchDescriptor<TabArchive>()) == 0,
            try context.fetchCount(FetchDescriptor<SpaceArchive>()) == 0,
            try context.fetchCount(FetchDescriptor<LibraryBlock>()) == 0
        else { throw Failure.occupied }
        let key = try cipher()
        for details in backup.spaces { context.insert(try SpaceArchive(details)) }
        for window in backup.windows {
            let tabs = try SavedTabs.restore(window.tabs)
            let bytes = try JSONEncoder().encode(SavedTabs(tabs))
            context.insert(
                TabArchive(window: window.id, payload: try key.seal(bytes, for: "window." + window.id.uuidString)))
        }
        for group in backup.groups {
            try insert(group.entries, into: group.collection, space: group.space, after: 0, context: context)
        }
        let windows = backup.windows.map(\.id)
        let profile = backup.initial ?? backup.spaces.first?.id ?? UUID()
        if backup.spaces.isEmpty {
            context.insert(try SpaceArchive(SpaceDetails(id: profile, name: "Personal", position: 0)))
        }
        context.insert(try RestoreRegistration(profile: profile, windows: windows))
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
        return (windows, profile)
    }
}
