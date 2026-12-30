import Foundation
import SwiftData

/// Local storage for ordinary windows.
protocol TabStore: Actor {
    /// Reads a window's last session.
    ///
    /// - Parameter window: The window to restore.
    /// - Returns: The validated session, or nil on first use.
    /// - Throws: Storage or validation errors.
    func load(_ window: UUID) async throws -> TabSession?

    /// Replaces a window's session or removes it when empty.
    ///
    /// - Parameters:
    ///   - session: The latest state of an ordinary window.
    ///   - window: The owner of this session.
    /// - Throws: Storage or encoding errors.
    func save(_ session: TabSession, for window: UUID) async throws

    /// Names every window with saved tabs, for a list of windows that got lost.
    ///
    /// - Returns: The windows of this space only, in no particular order.
    /// - Throws: Storage errors.
    func windows() async throws -> [UUID]
}

/// The shared local database in its role as a tab store.
typealias LocalTabStore = LocalStorage

extension LocalStorage: TabStore {
    private func record(_ window: UUID, in context: ModelContext) throws -> TabArchive? {
        var query = FetchDescriptor<TabArchive>(predicate: #Predicate { $0.window == window })
        query.fetchLimit = 2
        let rows = try context.fetch(query)
        guard rows.count <= 1 else { throw SavedTabs.Failure.invalid }
        return rows.first
    }

    func load(_ window: UUID) throws -> TabSession? { try readWindow(window, owner: nil) }

    /// Authenticates a session with its window and optional secondary profile identity.
    ///
    /// - Parameters:
    ///   - window: The stable session key.
    ///   - owner: The secondary space or nil for the original registry.
    /// - Returns: Validated tabs, or nil for an unused window.
    /// - Throws: A key, owner or decoding error.
    func readWindow(_ window: UUID, owner: UUID?) throws -> TabSession? {
        let key = try cipher()
        guard let row = try record(window, in: context()) else { return nil }
        return try SavedTabs.restore(
            key.open(row.payload, for: Self.windowPurpose(window, owner: owner), limit: 16 * 1024 * 1024))
    }

    func windows() throws -> [UUID] { try windows(owner: nil) }

    /// Names every saved window that authenticates for one space.
    ///
    /// - Parameter owner: The secondary space or nil for the original registry.
    /// - Returns: The windows of this space. A row of another space, or a damaged one, doesn’t count.
    /// - Throws: A key or database error.
    func windows(owner: UUID?) throws -> [UUID] {
        let key = try cipher()
        // The batches load from this context, so it must outlive them.
        let context = try context()
        var query = FetchDescriptor<TabArchive>()
        query.includePendingChanges = false
        var found: [UUID] = []
        for row in try context.fetch(query, batchSize: 4) {
            try Task.checkCancellation()
            let purpose = Self.windowPurpose(row.window, owner: owner)
            do { _ = try key.open(row.payload, for: purpose, limit: 16 * 1024 * 1024) } catch { continue }
            found.append(row.window)
        }
        return found
    }

    /// Counts the saved windows that no list names.
    ///
    /// - Parameter listed: Every window of every space, including the ones waiting for deletion.
    /// - Returns: The number of other rows.
    /// - Throws: A database error.
    func unlisted(_ listed: Set<UUID>) throws -> Int {
        var query = FetchDescriptor<TabArchive>()
        query.propertiesToFetch = [\.window]
        let context = try context()
        return try context.fetch(query).count { !listed.contains($0.window) }
    }

    func save(_ session: TabSession, for window: UUID) throws {
        try writeWindow(session, window: window, owner: nil)
    }

    /// Replaces tabs only within the authenticated window and profile.
    ///
    /// - Parameters:
    ///   - session: The new tab list, empty for removal.
    ///   - window: The stable session key.
    ///   - owner: The secondary space or nil for the original registry.
    /// - Throws: A key, owner or save error.
    func writeWindow(_ session: TabSession, window: UUID, owner: UUID?) throws {
        let key = try cipher()
        let context = try context()
        if let owner { try verifyOwner(owner, context) }
        let previous = try record(window, in: context)
        if let previous {
            _ = try key.open(previous.payload, for: Self.windowPurpose(window, owner: owner), limit: 16 * 1024 * 1024)
        }
        if session.tabs.isEmpty {
            if let previous { context.delete(previous) }
        } else {
            let payload = try JSONEncoder().encode(SavedTabs(session, includingIcons: true))
            guard payload.count <= 16 * 1024 * 1024, session.tabs.count <= 1000 else { throw SavedTabs.Failure.invalid }
            let sealed = try key.seal(payload, for: Self.windowPurpose(window, owner: owner))
            if let previous {
                previous.payload = sealed
            } else {
                context.insert(TabArchive(window: window, payload: sealed))
            }
        }
        if context.hasChanges { try context.save() }
    }
}

extension LocalStorage {
    /// Associates secondary tabs with their original space across launches.
    ///
    /// - Parameters:
    ///   - window: A restorable window key.
    ///   - owner: The secondary space or nil for the initial profile.
    /// - Returns: A purpose label for authenticated encryption.
    nonisolated static func windowPurpose(_ window: UUID, owner: UUID?) -> String {
        let prefix = owner.map { "space." + $0.uuidString + "." } ?? ""
        return prefix + "window." + window.uuidString
    }
}
