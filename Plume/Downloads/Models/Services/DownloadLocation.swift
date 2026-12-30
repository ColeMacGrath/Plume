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

    /// Restores the saved choice without waiting for its disk.
    ///
    /// The bookmark itself holds the folder’s name. The folder opens a moment later, away from the main actor, and a
    /// disk that isn’t connected stays that way until a file has to go there.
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
            if let saved {
                let values = URL.resourceValues(
                    forKeys: [.localizedNameKey, .nameKey, .pathKey], fromBookmarkData: saved)
                let path = values?.path.map { URL(filePath: $0).lastPathComponent }
                folderName = values?.localizedName ?? values?.name ?? path ?? folderName
                // Earlier files in this folder stay verifiable for Show in Finder.
                Task { if let url = await reach(mounting: false) { _ = begin(url) } }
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

        /// Finds the folder that receives the next completed download.
        ///
        /// - Parameter mounting: Whether macOS may connect the disk that holds it, which can take a while.
        /// - Returns: The folder, or nil when it can’t be reached.
        func reach(mounting: Bool = true) async -> URL? {
            guard let saved = bookmark else { return Self.systemDownloads }
            let found = await Self.resolve(saved, mounting: mounting)
            // The person can choose another folder while a slow disk answers.
            guard bookmark == saved else { return await reach(mounting: mounting) }
            if let found, folderName != found.name { folderName = found.name }
            return found?.url
        }

        @concurrent private static func resolve(_ data: Data, mounting: Bool) async -> (url: URL, name: String)? {
            var stale = false
            var options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
            if !mounting { options.insert(.withoutMounting) }
            guard
                let url = try? URL(
                    resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale), !stale
            else { return nil }
            return (url, FileManager.default.displayName(atPath: url.path(percentEncoded: false)))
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
            panel.directoryURL = await reach(mounting: false) ?? Self.systemDownloads
            guard await present(panel) == .OK, let url = panel.url,
                let data = try? url.bookmarkData(
                    options: [.withSecurityScope], includingResourceValuesForKeys: [.localizedNameKey],
                    relativeTo: nil)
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
        func reveal() async {
            guard let url = await reach(), begin(url) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    #else
        /// The app’s own folder, which the Files app shows under the app’s name.
        nonisolated static var systemDownloads: URL { URL.documentsDirectory }

        /// Finds the folder that receives the next completed download, which is always there.
        func reach() async -> URL? { Self.systemDownloads }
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
            panel.directoryURL = await reach(mounting: false) ?? Self.systemDownloads
            panel.prompt = String(localized: "Save")
            guard await present(panel) == .OK, let url = panel.url, DownloadPolicy.valid(url.lastPathComponent) else {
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
    /// - Returns: The delivered quarantined file, or why the staged copy stays.
    func deliver(_ staged: URL, chosen: Destination?) async -> Delivery {
        if let chosen { return await Self.deliver(staged, to: chosen) }
        if let folder = await reach(), begin(folder) {
            do {
                let delivered = try await Self.place(staged, in: folder)
                unreachable = false
                return .placed(delivered)
            } catch {
                // Another folder may still take it, and the settings say that this one did not.
            }
        }
        guard !Task.isCancelled else { return .refused }
        unreachable = true
        #if os(macOS)
            // The folder is missing or access was revoked. Ask once for this file.
            guard let picked = await ask(for: staged.lastPathComponent) else { return .refused }
            return await Self.deliver(staged, to: picked)
        #else
            return .refused
        #endif
    }

    private static func deliver(_ staged: URL, to chosen: Destination) async -> Delivery {
        do {
            return .placed(try await place(staged, selection: chosen))
        } catch let error as Displaced {
            return .displaced(error.original)
        } catch {
            return .refused
        }
    }

    /// What became of a verified file.
    nonisolated enum Delivery: Equatable, Sendable {
        /// The file is in the person’s folder.
        case placed(URL)
        /// The person’s folder is unchanged and the staged copy is still there.
        case refused
        /// The staged copy is still there, but the file it should replace could not go back to its place.
        ///
        /// The address says where that earlier file is now.
        case displaced(URL)
    }

    /// A failed replacement that left the earlier file somewhere else.
    nonisolated struct Displaced: Error {
        /// Where the earlier file is now.
        let original: URL
    }

    /// The steps of a delivery that depend on the volume and the system.
    nonisolated struct Steps: Sendable {
        /// Whether to try the exchange that only some volumes offer.
        var canSwap = true
        /// Where an earlier file goes when its own place is taken.
        var storage = DownloadFiles(root: DownloadPolicy.directory)
        /// Adds the quarantine mark and reads it back.
        var mark: @Sendable (URL) throws -> Void = { try DownloadPolicy.quarantine($0) }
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
    ///   - steps: What the volume and the system can do.
    /// - Returns: The delivered, quarantined file.
    /// - Throws: A file error for an existing target, a link or a failed quarantine readback. ``Displaced`` when the
    ///   earlier file could not go back.
    @concurrent static func place(
        _ staged: URL, at target: URL, replacing: Bool, steps: Steps = Steps()
    ) async throws -> URL {
        try copy(staged, to: target, original: replacing ? Destination(target).original : nil, steps: steps)
    }

    @concurrent private static func place(_ staged: URL, selection: Destination) async throws -> URL {
        try copy(staged, to: selection.url, original: selection.original)
    }

    private nonisolated static func copy(
        _ staged: URL, to target: URL, original: DownloadIdentity?, steps: Steps = Steps()
    ) throws -> URL {
        let manager = FileManager.default
        guard DownloadPolicy.valid(target.lastPathComponent), target.isFileURL,
            target.standardizedFileURL != staged.standardizedFileURL,
            try target.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
        else { throw CocoaError(.fileWriteInvalidFileName) }
        try Task.checkCancellation()
        let source = try DownloadIdentity(staged)
        let scratch = try manager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        // An earlier file that found no other place stays here.
        var isSpare = true
        defer { if isSpare { try? manager.removeItem(at: scratch) } }
        let ready = scratch.appending(path: UUID().uuidString, directoryHint: .notDirectory)
        try manager.copyItem(at: staged, to: ready)
        let copy = try DownloadIdentity(ready)
        guard copy.size == source.size, try DownloadIdentity(staged) == source else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try steps.mark(ready)
        try Task.checkCancellation()
        // The earlier file waits in the scratch folder until the new one passes every check.
        var earlier: URL?
        do {
            if let original {
                guard try DownloadIdentity(target) == original else { throw CocoaError(.fileWriteFileExists) }
                let aside = try exchange(target, with: ready, in: scratch, canSwap: steps.canSwap)
                earlier = aside
                // What came out shows what really was replaced.
                guard try DownloadIdentity(aside) == original else { throw CocoaError(.fileWriteFileExists) }
            }
            if original == nil || !manager.fileExists(atPath: target.path(percentEncoded: false)) {
                try claim(target, with: ready)
            }
            guard try DownloadIdentity(target) == copy else { throw CocoaError(.fileWriteUnknown) }
            // Nothing Plume delivers may stay without its mark.
            try steps.mark(target)
        } catch let failure {
            do { try undo(target, wrote: copy, earlier: earlier) } catch {
                guard let earlier else { throw failure }
                // Without room in the app’s storage it stays where it is. The person hears about either place.
                if let safe = try? steps.storage.adopt(earlier, as: target.lastPathComponent) {
                    throw Displaced(original: safe)
                }
                isSpare = false
                throw Displaced(original: earlier)
            }
            throw failure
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

    /// Takes the earlier file out of its place, in one step with the new one where the volume can do that.
    ///
    /// - Returns: The earlier file in the scratch folder. On volumes such as exFAT its place is still empty.
    private nonisolated static func exchange(
        _ target: URL, with ready: URL, in scratch: URL, canSwap: Bool
    ) throws -> URL {
        let place = target.path(percentEncoded: false)
        if canSwap, unsafe renamex_np(ready.path(percentEncoded: false), place, UInt32(RENAME_SWAP)) == 0 {
            return ready
        }
        let aside = scratch.appending(path: UUID().uuidString, directoryHint: .notDirectory)
        guard unsafe rename(place, aside.path(percentEncoded: false)) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return aside
    }

    /// Removes a copy that failed its checks and puts the earlier file back.
    ///
    /// A file that something else wrote there meanwhile is left alone.
    ///
    /// - Throws: A file error when the earlier file could not go back.
    private nonisolated static func undo(_ target: URL, wrote copy: DownloadIdentity, earlier: URL?) throws {
        let current = try Destination(target).original
        guard let earlier else {
            if current == copy { try FileManager.default.removeItem(at: target) }
            return
        }
        guard current != nil else { return try claim(target, with: earlier) }
        guard current == copy,
            unsafe rename(earlier.path(percentEncoded: false), target.path(percentEncoded: false)) == 0
        else { throw CocoaError(.fileWriteFileExists) }
    }
}
