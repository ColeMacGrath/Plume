import Foundation

/// An isolated grant store that can simulate a full disk.
actor FakeLocationStore: LocationStore {
    private var records = [String: LocationGrant]()
    private var writable = true

    /// Creates an isolated store, optionally with a remembered test site.
    ///
    /// - Parameter grants: Initial decisions indexed by their scoped digests.
    init(grants: [String: LocationGrant] = [:]) {
        records = grants
    }

    /// Permits or refuses subsequent writes.
    ///
    /// - Parameter allowed: Whether the next write succeeds.
    func allowWrites(_ allowed: Bool) {
        writable = allowed
    }

    func read() -> [String: LocationGrant] { records }

    func save(_ grants: [String: LocationGrant]) throws {
        guard writable else { throw CocoaError(.fileWriteOutOfSpace) }
        records = grants
    }
}
