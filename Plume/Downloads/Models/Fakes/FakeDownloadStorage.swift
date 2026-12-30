#if DEBUG
    import Foundation

    /// Exercises the real destination and removal paths with a forced quarantine failure.
    actor FakeDownloadStorage: DownloadStorage {
        /// A temporary destination supplied by the test.
        let disk: DownloadFiles
        private var allowedSeals: Int
        private var failedDiscards: Int
        /// How many removals were asked for.
        private(set) var discards = 0

        /// Creates a fake that fails quarantine verification after a limited number of successful checks.
        /// - Parameters:
        ///   - disk: A disposable directory using the normal storage implementation.
        ///   - allowedSeals: The number of successful checks before the simulated failure.
        ///   - failedDiscards: The number of removals that fail before one works.
        init(disk: DownloadFiles, allowedSeals: Int = 0, failedDiscards: Int = 0) {
            self.disk = disk
            self.failedDiscards = failedDiscards
            self.allowedSeals = allowedSeals
        }

        func prepare(_ suggestion: String, mime: String?) async throws -> URL {
            try await disk.prepare(suggestion, mime: mime)
        }

        func seal(_ url: URL, forgetting: Bool) async throws -> Bool {
            guard allowedSeals > 0 else { throw CocoaError(.fileWriteNoPermission) }
            allowedSeals -= 1
            return try await disk.seal(url, forgetting: forgetting)
        }

        func discard(_ url: URL) async throws {
            discards += 1
            if failedDiscards > 0 {
                failedDiscards -= 1
                throw CocoaError(.fileWriteNoPermission)
            }
            try await disk.discard(url)
        }
    }
#endif
