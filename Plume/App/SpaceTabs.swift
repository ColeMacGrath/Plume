import Foundation

/// Keeps the secondary window registry separate from the original profile's tabs.
actor SpaceTabs: TabStore {
    private let owner: UUID
    private let database: LocalStorage

    /// Creates a registry for one secondary profile.
    ///
    /// - Parameters:
    ///   - owner: The selected ordinary profile.
    ///   - database: The shared serial storage actor.
    init(owner: UUID, database: LocalStorage) {
        self.owner = owner
        self.database = database
    }

    func load(_ window: UUID) async throws -> TabSession? {
        try await database.readWindow(window, owner: owner)
    }

    func windows() async throws -> [UUID] { try await database.windows(owner: owner) }

    func save(_ session: TabSession, for window: UUID) async throws {
        try await database.writeWindow(session, window: window, owner: owner)
    }
}
