#if os(macOS)
    import AppKit
#endif
import Foundation

/// The disk boundary of a download.
nonisolated protocol DownloadStorage: Sendable {
    /// Creates an unused destination.
    ///
    /// - Parameters:
    ///   - suggestion: Untrusted server text.
    ///   - mime: Response type.
    /// - Returns: The new destination.
    /// - Throws: A file error when storage is unavailable.
    func prepare(_ suggestion: String, mime: String?) async throws -> URL

    /// Verifies the file and its quarantine.
    ///
    /// - Parameters:
    ///   - url: The transfer destination.
    ///   - forgetting: Whether the file must not say which website it came from.
    /// - Returns: Whether a PDF may open.
    /// - Throws: A verification or disk error.
    func seal(_ url: URL, forgetting: Bool) async throws -> Bool

    /// Removes a failed file within a single transfer directory.
    ///
    /// - Parameter url: The original destination.
    /// - Throws: An error if removal would be unsafe or fails.
    func discard(_ url: URL) async throws

    /// Gives a verified file that could not reach the person’s folder a lasting place in the app’s own storage.
    ///
    /// - Parameter url: The verified destination.
    /// - Returns: Where the file stays from now on.
    /// - Throws: A file error if it can’t move there.
    func keep(_ url: URL) async throws -> URL

    /// Drops whatever is left of a private window’s unfinished files.
    func finish() async
}

nonisolated extension DownloadStorage {
    /// Leaves the file where it is, because ordinary downloads start in lasting storage.
    func keep(_ url: URL) async throws -> URL { url }

    /// Does nothing, because an ordinary list outlives its transfers.
    func finish() async {}
}

/// File operations confined to fresh directories in the app container.
nonisolated struct DownloadFiles: DownloadStorage {
    /// Moves a file into a fresh directory of this folder.
    ///
    /// - Parameters:
    ///   - file: A file that Plume may move, on any volume.
    ///   - name: The name a person knows it by, or nil to keep the present one.
    /// - Returns: Its new place.
    /// - Throws: A file error that leaves the file where it was.
    func adopt(_ file: URL, as name: String? = nil) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let place = folder.appending(path: name ?? file.lastPathComponent, directoryHint: .notDirectory)
        do { try manager.moveItem(at: file, to: place) } catch {
            // The directory is empty, so a leftover changes nothing for the person.
            try? manager.removeItem(at: folder)
            throw error
        }
        return place
    }

    /// The app's download directory, replaced by a temporary directory in tests.
    let root: URL

    /// Prepares a private directory and leaves the destination absent for WebKit.
    ///
    /// - Parameters:
    ///   - suggestion: The suggested file name.
    ///   - mime: The response content type.
    /// - Returns: A fresh destination under the configured root.
    /// - Throws: A file error if the directory cannot be created.
    @concurrent func prepare(_ suggestion: String, mime: String?) async throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder.appending(path: DownloadPolicy.name(suggestion, mime: mime), directoryHint: .notDirectory)
    }

    /// Checks a completed regular file, preserving quarantine and verifying it from disk.
    ///
    /// - Parameters:
    ///   - url: The original destination selected by the browser.
    ///   - forgetting: Whether to remove the web address that Spotlight and Finder’s information window would show.
    /// - Returns: True only for a quarantined PDF with the expected header.
    /// - Throws: A file error for an unsafe destination or missing quarantine.
    @concurrent func seal(_ url: URL, forgetting: Bool = false) async throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
            try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
            try url.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
            url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL
        else { throw CocoaError(.fileReadInvalidFileName) }
        try DownloadPolicy.quarantine(url)
        if forgetting {
            let name = "com.apple.metadata:kMDItemWhereFroms"
            guard unsafe removexattr(url.path(percentEncoded: false), name, XATTR_NOFOLLOW) == 0 || errno == ENOATTR
            else { throw CocoaError(.fileWriteUnknown) }
        }
        guard url.pathExtension == "pdf" else { return false }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 5) == Data("%PDF-".utf8)
    }

    @concurrent func discard(_ url: URL) async throws { try remove(url) }

    /// Removes a regular file and its transfer directory, unless that still holds something else.
    ///
    /// - Parameter url: A destination made by ``prepare(_:mime:)``.
    /// - Throws: A file error for a link, another kind of file or a place outside the root.
    func remove(_ url: URL) throws {
        let folder = url.deletingLastPathComponent()
        guard url.isFileURL, folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
            UUID(uuidString: folder.lastPathComponent) != nil, DownloadPolicy.valid(url.lastPathComponent)
        else { throw CocoaError(.fileWriteInvalidFileName) }
        // Open folders stay the same ones, whatever takes their place meanwhile. A link is refused at each step.
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let base = unsafe open(Self.plain(root), flags)
        guard base >= 0 else { return try Self.ignoreMissing() }
        defer { close(base) }
        let inner = unsafe openat(base, folder.lastPathComponent, flags)
        guard inner >= 0 else { return try Self.ignoreMissing() }
        defer { close(inner) }
        var status = stat()
        if unsafe fstatat(inner, url.lastPathComponent, &status, AT_SYMLINK_NOFOLLOW) == 0 {
            guard status.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileWriteInvalidFileName) }
            if unsafe unlinkat(inner, url.lastPathComponent, 0) != 0 { try Self.ignoreMissing() }
        } else {
            try Self.ignoreMissing()
        }
        // This refuses a folder that still holds something else.
        _ = unsafe unlinkat(base, folder.lastPathComponent, AT_REMOVEDIR)
    }

    /// A folder’s path without a slash at its end, which would make macOS follow a link.
    private static func plain(_ folder: URL) -> String {
        let path = folder.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Accepts that something is already gone and reports any other failure of the last file call.
    private static func ignoreMissing() throws {
        let code = errno
        guard code == ENOENT else {
            throw CocoaError(
                .fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)])
        }
    }

    #if os(macOS)
        /// Opens the verified file with the system copy of Preview.
        ///
        /// - Parameter url: A completed quarantined PDF.
        /// - Throws: The workspace error if Preview cannot open.
        @MainActor static func preview(_ url: URL) async throws {
            let application = URL(filePath: "/System/Applications/Preview.app", directoryHint: .isDirectory)
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: .init())
        }
    #else
        /// Never opens a file by itself.
        ///
        /// The person opens it from the downloads list.
        ///
        /// - Parameter url: A completed PDF.
        /// - Throws: Always, because nothing was opened.
        @MainActor static func preview(_ url: URL) async throws { throw CocoaError(.featureUnsupported) }
    #endif
}
