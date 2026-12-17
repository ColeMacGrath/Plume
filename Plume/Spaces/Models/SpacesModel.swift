import Foundation
import Observation

/// Owns the website data lifetime of one space or private window.
@Observable final class SpacesModel {
    /// The ordinary profile used for local metadata, absent for temporary spaces.
    let identifier: UUID?
    private let storage: any WebsiteStorage
    /// Whether the space has finished deleting its data.
    private(set) var removed = false
    /// Whether deletion is in progress.
    private(set) var removing = false

    /// Creates a space without opening its website data.
    ///
    /// - Parameters:
    ///   - storage: The isolated store selected by the app.
    ///   - identifier: The profile identity associated with an ordinary space.
    init(storage: any WebsiteStorage, identifier: UUID? = nil) {
        self.identifier = identifier
        self.storage = storage
    }

    /// Creates a page for a tab in this space.
    ///
    /// - Parameter restoration: State from a tab belonging to this space.
    /// - Returns: An unopened page. Its store refuses to open views during or after deletion.
    func page(restoring restoration: PageRestoration) -> any PageEngine {
        storage.page(restoring: restoration)
    }

    /// Deletes website data after all the space's pages have closed.
    ///
    /// - Throws: The storage error if removal fails. The caller can retry.
    func remove() async throws {
        guard !removed else { return }
        guard !removing else { throw RemovalError.pending }
        removing = true
        defer { removing = false }
        try await storage.remove()
        removed = true
    }

    /// A conflicting request to delete the same space.
    enum RemovalError: Error {
        /// The first deletion has not finished.
        case pending
    }
}
