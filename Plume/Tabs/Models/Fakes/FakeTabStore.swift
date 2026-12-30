#if DEBUG
    import Foundation

    /// Keeps test sessions separate from all on-disk browsing data.
    actor FakeTabStore: TabStore {
        private var data: [UUID: Data] = [:]
        /// The number of saves requested by the model.
        private(set) var saves = 0

        private var failedWrites = 0
        private var failedReads = 0
        private var failDelete = false
        private let beforeSave: (@MainActor @Sendable () throws -> Void)?

        /// Creates a temporary store with an optional controlled save boundary.
        ///
        /// - Parameter beforeSave: Runs before each attempted write.
        init(beforeSave: (@MainActor @Sendable () throws -> Void)? = nil) {
            self.beforeSave = beforeSave
        }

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
            if read { failedReads = 1 }
            failDelete = delete
        }

        /// Fails a sequence of reads without changing the stored data.
        ///
        /// - Parameter count: The number of reads to fail.
        func failReads(_ count: Int) { failedReads = count }

        func load(_ window: UUID) throws -> TabSession? {
            if failedReads > 0 {
                failedReads -= 1
                throw SavedTabs.Failure.invalid
            }
            return try data[window].map(SavedTabs.restore)
        }

        func windows() throws -> [UUID] {
            if failedReads > 0 {
                failedReads -= 1
                throw SavedTabs.Failure.invalid
            }
            return Array(data.keys)
        }

        func save(_ session: TabSession, for window: UUID) async throws {
            try await beforeSave?()
            if !session.tabs.isEmpty, failedWrites > 0 {
                failedWrites -= 1
                throw SavedTabs.Failure.invalid
            }
            if session.tabs.isEmpty, failDelete {
                failDelete = false
                throw SavedTabs.Failure.invalid
            }
            saves += 1
            data[window] =
                session.tabs.isEmpty ? nil : try JSONEncoder().encode(SavedTabs(session, includingIcons: true))
        }
    }
#endif
