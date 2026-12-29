#if DEBUG
    import Foundation

    /// An in-memory set of ordinary space names and rules for tests.
    actor FakeSpaceStore: SpaceStore {
        private var values: [UUID: SpaceDetails] = [:]

        func spaces() -> [SpaceDetails] {
            values.values.sorted { $0.position < $1.position }
        }

        func space(_ id: UUID) throws -> SpaceDetails {
            guard let details = values[id] else { throw LocalStorage.Failure.invalid }
            return details
        }

        func saveSpace(_ details: SpaceDetails?) throws {
            guard let details else { throw LocalStorage.Failure.privateSession }
            try details.validate()
            values[details.id] = details
        }
    }
#endif
