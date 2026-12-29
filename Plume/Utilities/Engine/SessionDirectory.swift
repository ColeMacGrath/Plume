import Foundation

/// Temporary data with an exclusive lease.
///
/// Only a later Plume launch may reclaim an abandoned lease.
nonisolated final class SessionDirectory: Sendable {
    /// A directory private to this operation in the app container.
    let url: URL
    private let lease: FileHandle

    /// Creates and locks an empty marker before any private content is written.
    /// - Parameter upload: The document UUID for an upload, or nil for an isolated rule list.
    /// - Throws: A file error if a new private directory cannot be reserved.
    convenience init(upload: String? = nil) throws {
        if let upload, UUID(uuidString: upload)?.uuidString != upload {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try self.init(prefix: upload.map { "PlumeUpload-" + $0 + "-" } ?? "PlumeRules-")
    }

    /// Creates the folder for the unfinished files of one private window.
    ///
    /// - Returns: An empty, locked directory.
    /// - Throws: A file error if a new private directory cannot be reserved.
    static func forDownloads() throws -> SessionDirectory { try SessionDirectory(prefix: downloads) }

    private static let downloads = "PlumeDownloads-"

    /// Whether a folder has the place and the name of one made by ``forDownloads()``.
    ///
    /// - Parameter folder: The parent of a transfer’s own directory.
    /// - Returns: False for any other folder, whatever it holds.
    static func isForDownloads(_ folder: URL) -> Bool {
        let name = folder.lastPathComponent
        let suffix = String(name.suffix(36))
        return name == downloads + suffix && UUID(uuidString: suffix)?.uuidString == suffix
            && folder.deletingLastPathComponent().standardizedFileURL == URL.temporaryDirectory.standardizedFileURL
    }

    private init(prefix: String) throws {
        let root = URL.temporaryDirectory.appending(path: prefix + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        guard let handle = Self.acquire(root, create: true) else {
            try? FileManager.default.removeItem(at: root)
            throw CocoaError(.fileWriteNoPermission)
        }
        url = root
        lease = handle
    }

    /// Whether a file is directly inside this directory, and not a link to another place.
    ///
    /// - Parameter file: An address another app reported.
    /// - Returns: False for anything outside, in a folder below or behind a link.
    func holds(_ file: URL) -> Bool {
        guard file.isFileURL, file.lastPathComponent != ".plume-session",
            (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        else { return false }
        return file.resolvingSymlinksInPath().deletingLastPathComponent().pathComponents
            == url.resolvingSymlinksInPath().pathComponents
    }

    private static func acquire(_ root: URL, create: Bool) -> FileHandle? {
        let marker = root.appending(path: ".plume-session").path(percentEncoded: false)
        let flags = O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK
        let fd = unsafe open(marker, create ? flags | O_CREAT | O_EXCL : flags, 0o600)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard unsafe fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_uid == geteuid(), info.st_size == 0, info.st_mode & 0o777 == 0o600
        else { return nil }
        return file
    }

    deinit {
        let root = url
        let handle = lease
        Task.detached(priority: .utility) {
            withExtendedLifetime(handle) { try? FileManager.default.removeItem(at: root) }
        }
    }

    /// Reclaims only our marked, unlocked directories.
    ///
    /// Ignore links, unknown files and active sibling processes.
    static func reclaimAbandoned() {
        let manager = FileManager.default
        guard let items = try? manager.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: [])
        else { return }
        for root in items {
            let name = root.lastPathComponent
            guard ["PlumeRules-", "PlumeUpload-", downloads].contains(where: name.hasPrefix) else { continue }
            let suffix = String(name.suffix(36))
            guard UUID(uuidString: suffix)?.uuidString == suffix else { continue }
            if name != "PlumeRules-" + suffix, name != downloads + suffix {
                let page = String(name.dropFirst("PlumeUpload-".count).prefix(36))
                guard UUID(uuidString: page)?.uuidString == page,
                    name == "PlumeUpload-" + page + "-" + suffix
                else { continue }
            }
            var info = stat()
            guard unsafe lstat(root.path(percentEncoded: false), &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700,
                let handle = acquire(root, create: false)
            else { continue }
            withExtendedLifetime(handle) { try? manager.removeItem(at: root) }
        }
    }
}
