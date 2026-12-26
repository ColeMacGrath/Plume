#if os(macOS)
    import AppKit
#endif
import Foundation
import Observation

/// Where verified downloads are delivered, shared by every ordinary and private window.
///
/// Transfers are always written and verified inside the app's own staging folder first.
/// Only a complete, regular, quarantined file is copied to the person's folder, so a
/// cancelled or failed transfer never leaves partial data in Downloads.
///
/// The default is the system Downloads folder, reachable through the sandbox's
/// Downloads entitlement. Any other folder comes from an explicit open panel and is
/// remembered as an app-scoped, security-scoped bookmark. When the folder is missing or
/// access was revoked, Plume asks with a save panel and otherwise keeps the file in its
/// own storage, where Show in Finder still finds it.
@Observable final class DownloadLocation {
    /// The single location used by every browser window.
    static let shared: DownloadLocation = {
        #if DEBUG
            DownloadLocation(defaults: nil)
        #else
            DownloadLocation(defaults: .standard)
        #endif
    }()

    /// A display name for the selected folder, such as Downloads.
    private(set) var folderName: String
    /// Whether the person chose a folder other than the system Downloads folder.
    private(set) var custom: Bool
    /// Whether the last delivery could not reach the selected folder.
    private(set) var unreachable = false
    /// Whether Plume shows a save panel for every new download.
    var asks: Bool {
        didSet { defaults?.set(asks, forKey: Self.asksKey) }
    }

    /// Allows verified, explicitly requested PDFs to open after delivery in ordinary windows.
    var opensPDFs: Bool {
        didSet { defaults?.set(opensPDFs, forKey: Self.pdfKey) }
    }

    private static let pdfKey = "downloads.openVerifiedPDF"
    private static let bookmarkKey = "downloads.folderBookmark"
    private static let asksKey = "downloads.askEachTime"
    private let defaults: UserDefaults?
    private var bookmark: Data?
    @ObservationIgnored private var accessed: URL?

    /// Restores the saved choice without touching the folder until a download completes.
    ///
    /// - Parameter defaults: Preference storage, or nil to keep choices in memory.
    init(defaults: UserDefaults?) {
        self.defaults = defaults
        opensPDFs = defaults?.bool(forKey: Self.pdfKey) ?? false
        asks = defaults?.bool(forKey: Self.asksKey) ?? false
        let saved = defaults?.data(forKey: Self.bookmarkKey)
        bookmark = saved
        custom = saved != nil
        folderName = String(localized: "Downloads")
        #if os(macOS)
            if let saved, let url = Self.resolve(saved) {
                folderName = FileManager.default.displayName(atPath: url.path(percentEncoded: false))
                // Earlier files in this folder stay verifiable for Show in Finder.
                _ = begin(url)
            }
        #endif
    }

    #if os(macOS)
        /// The person's Downloads folder outside the sandbox container.
        static var systemDownloads: URL {
            let folder =
                FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL.homeDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
            return folder.resolvingSymlinksInPath()
        }

        /// The folder that receives the next completed download, if it can be reached.
        var folder: URL? {
            guard let bookmark else { return Self.systemDownloads }
            return Self.resolve(bookmark)
        }

        private static func resolve(_ data: Data) -> URL? {
            var stale = false
            guard
                let url = try? URL(
                    resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
                    bookmarkDataIsStale: &stale), !stale
            else { return nil }
            return url
        }

        /// Asks for a different folder with the system open panel.
        ///
        /// The panel's grant is turned into a security-scoped bookmark. Cancelling keeps the current choice.
        func choose() async {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = String(localized: "Choose")
            panel.message = String(localized: "Choose where Plume saves downloaded files.")
            panel.directoryURL = folder ?? Self.systemDownloads
            guard await present(panel) == .OK, let url = panel.url,
                let data = try? url.bookmarkData(
                    options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            else { return }
            release()
            if url.standardizedFileURL == Self.systemDownloads.standardizedFileURL {
                useDownloads()
                return
            }
            bookmark = data
            defaults?.set(data, forKey: Self.bookmarkKey)
            custom = true
            unreachable = false
            folderName = FileManager.default.displayName(atPath: url.path(percentEncoded: false))
        }

        /// Returns to the system Downloads folder and forgets the custom bookmark.
        func useDownloads() {
            release()
            bookmark = nil
            defaults?.removeObject(forKey: Self.bookmarkKey)
            custom = false
            unreachable = false
            folderName = String(localized: "Downloads")
        }

        /// Shows the selected folder in Finder.
        func reveal() {
            guard let url = folder, begin(url) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    #else
        /// The app’s own folder, which the Files app shows under the app’s name.
        nonisolated static var systemDownloads: URL { URL.documentsDirectory }

        /// The folder that receives the next completed download.
        var folder: URL? { Self.systemDownloads }
    #endif

    /// One destination and the file, if any, approved for replacement in the panel.
    nonisolated struct Destination: Sendable {
        /// The selected file URL.
        let url: URL
        /// The approved revision.
        ///
        /// Absence permits creation only.
        let original: DownloadIdentity?

        /// Records the panel decision without following a link or accepting an unreadable file.
        ///
        /// - Parameter url: The exact selection returned by the panel.
        /// - Throws: A file error when the selection cannot be checked.
        init(_ url: URL) throws {
            self.url = url
            do {
                original = try DownloadIdentity(url)
            } catch CocoaError.fileNoSuchFile { original = nil } catch CocoaError.fileReadNoSuchFile { original = nil }
        }
    }

    #if os(macOS)
        /// Asks where to save one file before the transfer starts.
        ///
        /// - Parameter name: The browser-selected safe name.
        /// - Returns: The file chosen in the save panel, or nil when the person cancels.
        func ask(for name: String) async -> Destination? {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            panel.directoryURL = folder ?? Self.systemDownloads
            panel.prompt = String(localized: "Save")
            guard await present(panel) == .OK, let url = panel.url, DownloadFiles.valid(url.lastPathComponent) else {
                return nil
            }
            return try? Destination(url)
        }
    #endif

    /// Copies a verified file from staging to the person's folder, asking when the folder is unavailable.
    ///
    /// - Parameters:
    ///   - staged: A sealed file under the app's staging folder.
    ///   - chosen: An exact file already approved in a save panel, if any.
    /// - Returns: The delivered quarantined file, or nil to keep the staged copy.
    func deliver(_ staged: URL, chosen: Destination?) async -> URL? {
        if let chosen { return try? await Self.place(staged, selection: chosen) }
        if let folder, begin(folder),
            let delivered = try? await Self.place(staged, in: folder)
        {
            unreachable = false
            return delivered
        }
        guard !Task.isCancelled else { return nil }
        unreachable = true
        #if os(macOS)
            // The folder is missing or access was revoked. Ask once for this file.
            guard let picked = await ask(for: staged.lastPathComponent) else { return nil }
            return try? await Self.place(staged, selection: picked)
        #else
            return nil
        #endif
    }

    #if os(macOS)
        // Keep one security scope open for the custom folder so later Show in Finder checks work.
        private func begin(_ url: URL) -> Bool {
            guard bookmark != nil else { return true }
            if accessed == url { return true }
            release()
            guard url.startAccessingSecurityScopedResource() else { return false }
            accessed = url
            return true
        }

        private func release() {
            accessed?.stopAccessingSecurityScopedResource()
            accessed = nil
        }
    #else
        private func begin(_ url: URL) -> Bool { true }
    #endif

    #if os(macOS)
        private func present(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
            if let window = NSApplication.shared.keyWindow, window.attachedSheet == nil {
                return await panel.beginSheetModal(for: window)
            }
            return await withCheckedContinuation { continuation in
                panel.begin { continuation.resume(returning: $0) }
            }
        }
    #endif

    /// Copies into a folder with the first free name, such as `Notes 2.zip`.
    ///
    /// - Parameters:
    ///   - staged: A sealed file in its staging directory.
    ///   - folder: The destination folder, already accessible.
    /// - Returns: The delivered, quarantined file.
    /// - Throws: A file error when the folder is missing, all 500 names are taken or verification fails.
    @concurrent static func place(_ staged: URL, in folder: URL) async throws -> URL {
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw CocoaError(.fileNoSuchFile) }
        let name = staged.lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let suffix = (name as NSString).pathExtension
        for index in 1...500 {
            let candidate = index == 1 ? name : "\(stem) \(index)" + (suffix.isEmpty ? "" : ".\(suffix)")
            let target = folder.appending(path: candidate, directoryHint: .notDirectory)
            do {
                if FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) { continue }
                return try copy(staged, to: target, original: nil)
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Copies one file, confirms its quarantine from disk, then removes the staged copy.
    ///
    /// A copy on the same APFS volume is a clone. On a verification failure the copy is removed
    /// and the staged file stays available.
    ///
    /// - Parameters:
    ///   - staged: A sealed file in its staging directory.
    ///   - target: The exact destination.
    ///   - replacing: Whether a save panel already confirmed replacing a regular file there.
    /// - Returns: The delivered, quarantined file.
    /// - Throws: A file error for an existing target, a link or a failed quarantine readback.
    @concurrent static func place(_ staged: URL, at target: URL, replacing: Bool) async throws -> URL {
        try copy(staged, to: target, original: replacing ? Destination(target).original : nil)
    }

    @concurrent private static func place(_ staged: URL, selection: Destination) async throws -> URL {
        try copy(staged, to: selection.url, original: selection.original)
    }

    private nonisolated static func copy(_ staged: URL, to target: URL, original: DownloadIdentity?) throws -> URL {
        let manager = FileManager.default
        guard DownloadFiles.valid(target.lastPathComponent), target.isFileURL,
            target.standardizedFileURL != staged.standardizedFileURL,
            try target.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw CocoaError(.fileWriteInvalidFileName) }
        try Task.checkCancellation()
        let source = try DownloadIdentity(staged)
        let scratch = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? manager.removeItem(at: scratch) }
        let ready = scratch.appending(path: UUID().uuidString, directoryHint: .notDirectory)
        try manager.copyItem(at: staged, to: ready)
        let copy = try DownloadIdentity(ready)
        guard copy.size == source.size, try DownloadIdentity(staged) == source else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try DownloadFiles.quarantine(ready)
        try Task.checkCancellation()
        if let original {
            try replace(target, approved: original, with: ready)
        } else {
            try claim(target, with: ready)
        }
        guard try DownloadIdentity(target) == copy else { throw CocoaError(.fileWriteUnknown) }
        do { try DownloadFiles.quarantine(target) } catch {
            // Nothing Plume delivers may stay without its mark.
            try manager.removeItem(at: target)
            throw error
        }
        if (try? DownloadIdentity(staged)) == source {
            let root = staged.deletingLastPathComponent().deletingLastPathComponent()
            // The delivered copy is complete, so a leftover in the app’s own storage isn’t a failure.
            try? DownloadFiles(root: root).remove(staged)
        }
        return target
    }

    /// Moves a finished copy to a name that nothing uses.
    ///
    /// Both paths are on the destination volume. A name taken during the copy is never overwritten.
    private nonisolated static func claim(_ target: URL, with ready: URL) throws {
        let from = ready.path(percentEncoded: false)
        let to = target.path(percentEncoded: false)
        if unsafe renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 { return }
        if errno == EEXIST { throw CocoaError(.fileWriteFileExists) }
        guard errno == ENOTSUP || errno == EINVAL else { throw CocoaError(.fileWriteUnknown) }
        // Volumes such as exFAT lack that move. An empty file takes the free name first, then the copy replaces it.
        let place = unsafe open(to, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard place >= 0 else { throw CocoaError(errno == EEXIST ? .fileWriteFileExists : .fileWriteUnknown) }
        close(place)
        guard unsafe rename(from, to) == 0 else {
            _ = unsafe unlink(to)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Puts a finished copy where the person agreed to replace one exact file.
    private nonisolated static func replace(_ target: URL, approved: DownloadIdentity, with ready: URL) throws {
        guard try DownloadIdentity(target) == approved else { throw CocoaError(.fileWriteFileExists) }
        let from = ready.path(percentEncoded: false)
        let to = target.path(percentEncoded: false)
        guard unsafe renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 else {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: ready, options: .usingNewMetadataOnly)
            return
        }
        // The two files changed places, so what is here now shows what really was replaced.
        if (try? DownloadIdentity(ready)) == approved { return }
        guard unsafe renamex_np(from, to, UInt32(RENAME_SWAP)) == 0 else { throw CocoaError(.fileWriteUnknown) }
        throw CocoaError(.fileWriteFileExists)
    }
}
