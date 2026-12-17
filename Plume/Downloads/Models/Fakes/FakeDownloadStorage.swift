#if DEBUG
    import Foundation

    /// Exercises the real destination and removal paths with a forced quarantine failure.
    nonisolated struct FakeDownloadStorage: DownloadStorage {
        /// A temporary destination supplied by the test.
        let disk: DownloadFiles

        func prepare(_ suggestion: String, mime: String?) async throws -> URL {
            try await disk.prepare(suggestion, mime: mime)
        }

        func seal(_ url: URL) async throws -> Bool {
            throw CocoaError(.fileWriteNoPermission)
        }

        func discard(_ url: URL) async throws {
            try await disk.discard(url)
        }
    }
#endif
