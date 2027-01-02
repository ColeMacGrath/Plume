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

    /// Verifies an encrypted backup without inferring a plaintext format from untrusted bytes.
    ///
    /// - Parameters:
    ///   - data: The complete file.
    ///   - keys: The source of local keys.
    /// - Returns: Bounded JSON that still needs field validation.
    /// - Throws: An error for missing keys, invalid headers or authentication failure.
    static func open(_ data: Data, using keys: any StorageKeys) throws -> Data {
        guard data.count <= limit else { throw LocalStorage.Failure.invalid }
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
        /// The secondary profile for this window, absent on legacy or primary records.
        var owner: UUID? = nil
    }

    /// One collection within an ordinary space.
    struct Group: Codable {
        /// The owning space identifier.
        let space: UUID
        /// Whether the records are visits, archived tabs or bookmarks.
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
        let scoped = windows.contains { $0.owner != nil }
        guard version == (scoped ? 2 : 1), !scoped || initial != nil, owners.count == spaces.count,
            spaces.count <= 1000,
            windows.count <= 1000, Set(windows.map(\.id)).count == windows.count,
            groups.count <= owners.count * 3
        else { throw LocalStorage.Failure.invalid }
        if let initial, !owners.contains(initial) { throw LocalStorage.Failure.invalid }
        for space in spaces {
            guard space.httpSites.isEmpty, space.autoplaySites.isEmpty, space.downloadSites.isEmpty else {
                throw LocalStorage.Failure.invalid
            }
            try space.validate()
        }
        for window in windows {
            if let id = window.owner, !owners.contains(id) || id == initial { throw LocalStorage.Failure.invalid }
            _ = try SavedTabs.restore(window.tabs)
        }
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
    ///   - secondary: Windows restored to additional spaces.
    /// - Throws: An encoding error.
    init(profile: UUID, windows: [UUID], secondary: [UUID: [UUID]] = [:]) throws {
        self.profile = profile
        if secondary.isEmpty {
            self.windows = try JSONEncoder().encode(windows)
        } else {
            var groups = secondary
            groups[profile] = windows
            self.windows = try JSONEncoder().encode(groups)
        }
    }
}

extension LocalStorage {
    /// Reads a committed restore when a command stopped before publishing its preferences.
    ///
    /// - Returns: The restored identifiers or nil if there is no outstanding restore.
    /// - Throws: A storage or validation error.
    func registration() throws -> (windows: [UUID], profile: UUID, secondary: [UUID: [UUID]])? {
        let context = try context()
        let rows = try context.fetch(FetchDescriptor<RestoreRegistration>())
        guard let row = rows.first else { return nil }
        _ = try cipher()
        guard rows.count == 1, row.windows.count <= 90000 else { throw Failure.invalid }
        try verifyOwner(row.profile, context)
        let decoder = JSONDecoder()
        if let windows = try? decoder.decode([UUID].self, from: row.windows) {
            guard windows.count <= 1000, Set(windows).count == windows.count else { throw Failure.invalid }
            return (windows, row.profile, [:])
        }
        var groups = try decoder.decode([UUID: [UUID]].self, from: row.windows)
        let ids = groups.values.flatMap { $0 }
        guard ids.count <= 1000, Set(ids).count == ids.count, groups.count <= 1000,
            let windows = groups.removeValue(forKey: row.profile)
        else { throw Failure.invalid }
        for (owner, list) in groups {
            try verifyOwner(owner, context)
            for id in list {
                guard try readWindow(id, owner: owner) != nil else { throw Failure.invalid }
            }
        }
        return (windows, row.profile, groups)
    }

    /// Retires recovery information after a later launch observed both preferences.
    ///
    /// - Throws: A storage error.
    func acknowledgeRegistration() throws {
        let context = try context()
        guard try context.fetchCount(FetchDescriptor<RestoreRegistration>()) > 0 else { return }
        _ = try cipher()
        try RestoreRegistration.clear(in: context)
    }

    /// Exports the selected registry and all local collections without opening a website.
    ///
    /// - Parameters:
    ///   - windows: The windows of the first space. If their list is lost, every window that storage has counts.
    ///   - initial: The ordinary profile associated with these windows.
    ///   - secondary: Finds the list of a secondary space.
    /// - Returns: A bounded encoded backup.
    /// - Throws: Storage, encoding or validation errors.
    func exportBackup(
        windows: WindowRegistry, initial: UUID? = nil,
        secondary: @Sendable (UUID) -> WindowRegistry = { _ in WindowRegistry([WindowRegistry.shared]) }
    ) throws -> Data {
        let context = try context()
        let key = try cipher()
        if let initial {
            try SpaceArchive.register(initial, using: context, key: key)
            if context.hasChanges { try context.save() }
        }
        var spaces = try spaces()
        for index in spaces.indices {
            spaces[index].httpSites = []
            spaces[index].autoplaySites = []
            spaces[index].downloadSites = []
        }
        var saved = LocalBackup(initial: initial, spaces: spaces, windows: [], groups: [])
        var remaining = LocalBackup.limit
        for id in try restorable(windows, owner: nil) {
            guard let session = try restorable(id, in: windows, owner: nil) else { continue }
            let tabs = try JSONEncoder().encode(SavedTabs(session))
            guard tabs.count <= remaining else { throw Failure.invalid }
            remaining -= tabs.count
            saved.windows.append(.init(id: id, tabs: tabs))
        }
        for space in spaces {
            if let initial, space.id != initial {
                let list = secondary(space.id)
                for id in try restorable(list, owner: space.id) {
                    try Task.checkCancellation()
                    guard let session = try restorable(id, in: list, owner: space.id) else { continue }
                    let tabs = try JSONEncoder().encode(SavedTabs(session))
                    guard tabs.count <= remaining, saved.windows.count < 1000 else { throw Failure.invalid }
                    remaining -= tabs.count
                    saved.version = 2
                    saved.windows.append(.init(id: id, tabs: tabs, owner: space.id))
                }
            }
            for collection in [LibraryCollection.history, .bookmarks, .archive] {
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

    /// Completes a lost list with the windows that storage still has.
    private func restorable(_ list: WindowRegistry, owner: UUID?) throws -> [UUID] {
        guard list.isLost else { return list.available }
        let known = list.pendingDeletion.union(list.available)
        return try list.available + windows(owner: owner).filter { !known.contains($0) }
    }

    /// Reads one window without tabs that a person closed while their removal couldn’t be saved.
    private func restorable(_ id: UUID, in list: WindowRegistry, owner: UUID?) throws -> TabSession? {
        guard let session = try readWindow(id, owner: owner), list.pinsOnly.contains(id) else {
            return try readWindow(id, owner: owner)
        }
        let pins = session.closedPins
        return pins.isEmpty ? nil : TabSession(tabs: pins, selection: nil)
    }

    /// Restores validated data into empty storage in one save.
    ///
    /// - Parameter data: The untrusted backup.
    /// - Returns: Restored windows and the new profile for the first browser launch.
    /// - Throws: A validation or storage error without replacing any existing records.
    func restoreBackup(_ data: Data) throws -> (windows: [UUID], initial: UUID?) {
        let contents = try LocalBackup.open(data, using: keys)
        let backup = try LocalBackup.freshProfiles(from: contents)
        let context = try context()
        guard try context.fetchCount(FetchDescriptor<RestoreRegistration>()) == 0,
            try context.fetchCount(FetchDescriptor<TabArchive>()) == 0,
            try context.fetchCount(FetchDescriptor<SpaceArchive>()) == 0,
            try context.fetchCount(FetchDescriptor<LibraryBlock>()) == 0
        else { throw Failure.occupied }
        let key = try cipher()
        for details in backup.spaces { context.insert(try SpaceArchive(details, key: key)) }
        for window in backup.windows {
            let tabs = try SavedTabs.restore(window.tabs)
            let bytes = try JSONEncoder().encode(SavedTabs(tabs))
            context.insert(
                TabArchive(
                    window: window.id,
                    payload: try key.seal(bytes, for: Self.windowPurpose(window.id, owner: window.owner))))
        }
        for group in backup.groups {
            try insert(group.entries, into: group.collection, space: group.space, after: 0, context: context)
        }
        var windows: [UUID] = []
        var secondary: [UUID: [UUID]] = [:]
        for window in backup.windows {
            if let owner = window.owner {
                secondary[owner, default: []].append(window.id)
            } else {
                windows.append(window.id)
            }
        }
        let profile = backup.initial ?? backup.spaces.first?.id ?? UUID()
        if backup.spaces.isEmpty {
            context.insert(try SpaceArchive(SpaceDetails(id: profile, name: "Personal", position: 0), key: key))
        }
        context.insert(try RestoreRegistration(profile: profile, windows: windows, secondary: secondary))
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
        return (windows, profile)
    }
}

extension LocalBackup {
    /// Assigns new WebKit identities so a file cannot choose an existing cookie store.
    ///
    /// - Parameter data: The bounded local file.
    /// - Returns: A snapshot with consistent, freshly generated profile references.
    /// - Throws: A validation or decoding error.
    nonisolated static func freshProfiles(from data: Data) throws -> LocalBackup {
        guard data.count <= LocalBackup.limit else { throw LocalStorage.Failure.invalid }
        var backup = try JSONDecoder().decode(LocalBackup.self, from: data)
        try backup.validate()
        var mapping: [UUID: UUID] = [:]
        backup.spaces = backup.spaces.map { space in
            let id = UUID()
            mapping[space.id] = id
            return SpaceDetails(
                id: id, name: space.name, position: space.position, tint: space.tint, icon: space.icon,
                blockedScripts: space.blockedScripts)
        }
        backup.initial = backup.initial.flatMap { mapping[$0] }
        for index in backup.windows.indices {
            if let owner = backup.windows[index].owner {
                guard let fresh = mapping[owner] else { throw LocalStorage.Failure.invalid }
                backup.windows[index].owner = fresh
            }
        }
        backup.groups = try backup.groups.map { group in
            guard let id = mapping[group.space] else { throw LocalStorage.Failure.invalid }
            return LocalBackup.Group(space: id, collection: group.collection, entries: group.entries)
        }
        return backup
    }
}
