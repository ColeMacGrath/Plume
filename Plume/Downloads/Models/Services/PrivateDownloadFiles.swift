import Foundation

/// Keeps the unfinished files of one private window in a folder that disappears with it.
///
/// ``SessionDirectory`` holds a lease on the folder. If Plume ends before the cleanup, the next launch removes it.
actor PrivateDownloadFiles: DownloadStorage {
    private let kept: DownloadFiles
    private var session: SessionDirectory?
    private var isFinished = false

    /// Prepares storage without touching the disk until a download starts.
    ///
    /// - Parameter kept: Where a saved file stays when it can’t reach the person’s folder.
    init(kept: DownloadFiles = DownloadFiles(root: DownloadPolicy.directory)) { self.kept = kept }

    /// The folder for unfinished files, absent before the first download and after the window closed.
    var folder: URL? { session?.url }

    private func files() throws -> DownloadFiles {
        guard let session else { throw CocoaError(.fileNoSuchFile) }
        return DownloadFiles(root: session.url)
    }

    func prepare(_ suggestion: String, mime: String?) async throws -> URL {
        guard !isFinished else { throw CocoaError(.fileWriteNoPermission) }
        if session == nil { session = try SessionDirectory.forDownloads() }
        return try await files().prepare(suggestion, mime: mime)
    }

    func seal(_ url: URL, forgetting: Bool) async throws -> Bool {
        try await files().seal(url, forgetting: forgetting)
    }

    func keep(_ url: URL) async throws -> URL { try kept.adopt(url) }

    func discard(_ url: URL) async throws { try await files().discard(url) }

    func finish() {
        isFinished = true
        // The folder goes even when one of its files could not be removed alone.
        session = nil
    }
}
