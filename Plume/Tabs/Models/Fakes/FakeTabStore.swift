#if DEBUG
    import Foundation

    /// Keeps test sessions separate from all on-disk browsing data.
    actor FakeTabStore: TabStore {
        private var data: [UUID: Data] = [:]
        /// The number of saves requested by the model.
        private(set) var saves = 0

        private var failedWrites = 0
        private var failRead = false
        private var failDelete = false

        /// Fails a sequence of nonempty writes without changing the stored data.
        ///
        /// - Parameter count: The number of writes to fail.
        func failWrites(_ count: Int) { failedWrites = count }

        /// Makes the next read or deletion throw without changing the stored data.
        ///
        /// - Parameters:
        ///   - read: Whether to fail a read.
        ///   - delete: Whether to fail a deletion.
        func failNext(read: Bool = false, delete: Bool = false) {
            failRead = read
            failDelete = delete
        }

        func load(_ window: UUID) throws -> TabSession? {
            if failRead {
                failRead = false
                throw SavedTabs.Failure.invalid
            }
            return try data[window].map(SavedTabs.restore)
        }

        func save(_ session: TabSession, for window: UUID) throws {
            if !session.tabs.isEmpty, failedWrites > 0 {
                failedWrites -= 1
                throw SavedTabs.Failure.invalid
            }
            if session.tabs.isEmpty, failDelete {
                failDelete = false
                throw SavedTabs.Failure.invalid
            }
            saves += 1
            data[window] = session.tabs.isEmpty ? nil : try JSONEncoder().encode(SavedTabs(session))
        }
    }
#endif
