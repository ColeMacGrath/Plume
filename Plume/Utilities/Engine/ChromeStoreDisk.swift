import Foundation

/// Keeps the list of Chrome extensions on this Mac, with their icons in files of their own.
///
/// The list decides what Chromium may load, so it stays small and is complete on disk before a change counts. Icons
/// only decorate. ``ChromeStore`` writes one list at a time.
nonisolated struct ChromeStoreDisk: Sendable {
    /// What the last start left.
    enum Contents {
        /// The saved extensions, or none on a new installation.
        case list([ChromeStore.Item])
        /// A list exists but can’t be read, so nothing may replace it.
        case unreadable
    }

    /// The largest list that is written or read.
    static let limit = 32 << 20
    /// The largest icon that is kept.
    static let iconLimit = 524_288

    /// Where the list and the icons are.
    let folder: URL

    private var file: URL { folder.appending(path: "Installed.json", directoryHint: .notDirectory) }
    private var icons: URL { folder.appending(path: "Icons", directoryHint: .isDirectory) }

    /// Reads the list.
    ///
    /// - Returns: The extensions. A list from before icons had their own files still holds them.
    func read() -> Contents {
        do {
            guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.limit else {
                return .unreadable
            }
            return .list(try JSONDecoder().decode([ChromeStore.Item].self, from: Data(contentsOf: file)))
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return .list([])
        } catch {
            return .unreadable
        }
    }

    /// Replaces the list.
    ///
    /// - Parameter items: Every installed extension.
    /// - Throws: A file error, or ``ChromeStore/Refusal/full`` for a list that the next start couldn’t read.
    @concurrent func save(_ items: [ChromeStore.Item]) async throws {
        let data = try JSONEncoder().encode(items)
        guard data.count <= Self.limit else { throw ChromeStore.Refusal.full }
        try makeFolder(folder)
        try DurableRecord.write(data, to: file)
    }

    /// Puts a list that can’t be read beside the new one, so the person can start again.
    ///
    /// - Throws: A file error. The list then stays where it is.
    @concurrent func setAside() async throws {
        let name = "Unreadable-" + UUID().uuidString + ".json"
        try FileManager.default.moveItem(at: file, to: folder.appending(path: name, directoryHint: .notDirectory))
    }

    /// Reads the icons of some extensions.
    ///
    /// - Parameter ids: Their store identifiers.
    /// - Returns: Icons by identifier. A missing one is absent.
    @concurrent func icons(for ids: [String]) async -> [String: Data] {
        var found: [String: Data] = [:]
        for id in ids where ChromePackage.isIdentifier(id) {
            let icon = icons.appending(path: id, directoryHint: .notDirectory)
            guard let size = try? icon.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.iconLimit else {
                continue
            }
            // Without an icon the extension shows a puzzle piece.
            found[id] = try? Data(contentsOf: icon)
        }
        return found
    }

    /// Keeps an extension’s icon, or forgets it.
    ///
    /// - Parameters:
    ///   - icon: The picture, or nil to delete it.
    ///   - id: The store identifier.
    @concurrent func keep(_ icon: Data?, for id: String) async {
        guard ChromePackage.isIdentifier(id) else { return }
        let place = icons.appending(path: id, directoryHint: .notDirectory)
        // Only decoration, so a failure costs the picture and nothing else.
        if let icon, icon.count <= Self.iconLimit {
            try? makeFolder(icons)
            try? icon.write(to: place, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: place)
        }
    }

    /// Deletes the files of a finished download, which can be many.
    ///
    /// - Parameter workspace: A folder that Plume made for one package.
    @concurrent func discard(_ workspace: URL) async {
        // The system empties this folder too.
        try? FileManager.default.removeItem(at: workspace)
    }

    private func makeFolder(_ folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
