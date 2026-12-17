import Foundation
import SwiftData

/// Local storage for ordinary windows.
protocol TabStore: Actor {
    /// Reads a window's last session.
    ///
    /// - Parameter window: The window to restore.
    /// - Returns: The validated session, or nil on first use.
    /// - Throws: Storage or validation errors.
    func load(_ window: UUID) throws -> TabSession?

    /// Replaces a window's session or removes it when empty.
    ///
    /// - Parameters:
    ///   - session: The latest state of an ordinary window.
    ///   - window: The owner of this session.
    /// - Throws: Storage or encoding errors.
    func save(_ session: TabSession, for window: UUID) throws
}

/// Serializes local reads and writes away from the main actor.
actor LocalTabStore: TabStore {
    /// The shared database for ordinary windows.
    static let shared = LocalTabStore()
    private var container: ModelContainer?
    private let temporary: Bool
    private let location: URL?

    /// Creates a lazy store.
    ///
    /// - Parameters:
    ///   - temporary: Whether records live only in memory for tests.
    ///   - location: An isolated on-disk database for relaunch tests.
    init(temporary: Bool = false, location: URL? = nil) {
        self.location = location
        self.temporary = temporary
    }

    private func context() throws -> ModelContext {
        if let container { return ModelContext(container) }
        let config =
            location.map { ModelConfiguration("Tabs", url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration("Tabs", isStoredInMemoryOnly: temporary, cloudKitDatabase: .none)
        let database = try ModelContainer(for: TabArchive.self, configurations: config)
        container = database
        return ModelContext(database)
    }

    private func record(_ window: UUID, in context: ModelContext) throws -> TabArchive? {
        var query = FetchDescriptor<TabArchive>(predicate: #Predicate { $0.window == window })
        query.fetchLimit = 2
        let rows = try context.fetch(query)
        guard rows.count <= 1 else { throw SavedTabs.Failure.invalid }
        return rows.first
    }

    func load(_ window: UUID) throws -> TabSession? {
        guard let row = try record(window, in: context()) else { return nil }
        return try SavedTabs.restore(row.payload)
    }

    func save(_ session: TabSession, for window: UUID) throws {
        let context = try context()
        let previous = try record(window, in: context)
        if session.tabs.isEmpty {
            if let previous { context.delete(previous) }
        } else {
            let payload = try JSONEncoder().encode(SavedTabs(session))
            guard payload.count <= 16 * 1024 * 1024, session.tabs.count <= 1000 else { throw SavedTabs.Failure.invalid }
            if let previous {
                previous.payload = payload
            } else {
                context.insert(TabArchive(window: window, payload: payload))
            }
        }
        if context.hasChanges { try context.save() }
    }
}
