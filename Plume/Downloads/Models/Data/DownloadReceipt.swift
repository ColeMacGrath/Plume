import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A regular file revision captured at consent or delivery, independent of its path.
nonisolated struct DownloadIdentity: Codable, Equatable, Sendable {
    private let device: UInt64
    private let inode: UInt64
    private let modified: Date
    /// Length in bytes, checked before installing a copy.
    let size: UInt64

    /// Reads fresh filesystem metadata for one plain file.
    ///
    /// - Parameter url: A destination or staged file.
    /// - Throws: A file error for links, directories or unavailable metadata.
    init(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        guard attributes[.type] as? FileAttributeType == .typeRegular,
            let device = attributes[.systemNumber] as? NSNumber,
            let inode = attributes[.systemFileNumber] as? NSNumber,
            let modified = attributes[.modificationDate] as? Date,
            let size = attributes[.size] as? NSNumber
        else { throw CocoaError(.fileWriteFileExists) }
        self.device = device.uint64Value
        self.inode = inode.uint64Value
        self.modified = modified
        self.size = size.uint64Value
    }
}

/// A completed download’s location and original server, without a request URL.
nonisolated struct DownloadReceipt: Codable, Identifiable, Transferable, Sendable {
    /// The unique staging directory allocated for this file, also its stable identity.
    let id: UUID
    /// The file's name inside its folder.
    let name: String
    /// The absolute folder chosen by the person, or nil for a file kept in the app's own storage.
    ///
    /// Receipts saved before delivery to a chosen folder decode with nil.
    let folder: String?
    /// The original HTTPS authority, including nonstandard ports.
    let site: String
    /// Whether the original suggestion or content indicated potential active content.
    let caution: Bool
    /// Whether the content started like a program, absent in receipts of earlier versions.
    private let program: Bool?
    /// Whether opening the file can run or install something.
    var runsCode: Bool { program == true || DownloadPolicy.runsCode(name) }
    private let revision: DownloadIdentity?

    /// Reconstructs a receipt from a target under the current download root.
    ///
    /// - Parameters:
    ///   - url: The quarantined destination.
    ///   - site: The original server.
    ///   - caution: Whether the file could be active content.
    ///   - program: Whether the content starts like a program.
    init?(url: URL, site: String, caution: Bool, program: Bool = false) {
        guard let directory = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent) else { return nil }
        id = directory
        name = url.lastPathComponent
        folder = nil
        revision = try? DownloadIdentity(url)
        self.site = site
        self.caution = caution
        self.program = program
        guard destination == url else { return nil }
    }

    /// Records a file delivered from its staging directory to a folder the person chose.
    ///
    /// - Parameters:
    ///   - id: The staging directory identifier of the original transfer.
    ///   - url: The delivered, quarantined file.
    ///   - site: The original server.
    ///   - caution: Whether the file could be active content.
    ///   - program: Whether the content starts like a program.
    init?(id: UUID, delivered url: URL, site: String, caution: Bool, program: Bool = false) {
        guard let revision = try? DownloadIdentity(url) else { return nil }
        self.revision = revision
        self.id = id
        name = url.lastPathComponent
        #if os(macOS)
            folder = url.deletingLastPathComponent().path(percentEncoded: false)
        #else
            // An update can move the app’s container, so its absolute path would stop working.
            folder = Self.documents
        #endif
        self.site = site
        self.caution = caution
        self.program = program
        guard destination?.standardizedFileURL == url.standardizedFileURL else { return nil }
    }

    /// A validated location, absent for a malformed receipt.
    var destination: URL? {
        guard DownloadPolicy.valid(name),
            site.utf8.count <= 260, let server = URL(string: "https://" + site, encodingInvalidCharacters: false),
            WebAddress(server)?.authority == site
        else { return nil }
        guard let folder else {
            return DownloadPolicy.directory.appending(path: id.uuidString, directoryHint: .isDirectory)
                .appending(path: name, directoryHint: .notDirectory)
        }
        #if os(iOS)
            guard folder == Self.documents else { return nil }
            return DownloadLocation.systemDownloads.appending(path: name, directoryHint: .notDirectory)
        #else
            let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
            guard folder.hasPrefix("/"), folder.utf8.count <= 1024,
                !parts.contains(where: { $0 == ".." || $0 == "." }),
                folder.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control })
            else { return nil }
            return URL(filePath: folder, directoryHint: .isDirectory).appending(
                path: name, directoryHint: .notDirectory)
        #endif
    }

    #if os(iOS)
        /// Stands for the app’s own documents folder, the only place that receives files.
        private static let documents = "Documents"
    #endif

    /// Checks the saved location again without adding a missing quarantine mark.
    ///
    /// - Returns: A regular, quarantined file at the recorded location.
    /// - Throws: A read error for a missing or substituted target.
    @concurrent func verified() async throws -> URL {
        guard let file = destination else { throw CocoaError(.fileReadInvalidFileName) }
        let folders = (folder == nil ? [DownloadPolicy.directory] : []) + [file.deletingLastPathComponent()]
        for folder in folders {
            let values = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isDirectory == true, values.isSymbolicLink == false else {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else {
            throw CocoaError(.fileReadNoPermission)
        }
        #if os(macOS)
            guard try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false
            else { throw CocoaError(.fileReadNoPermission) }
        #endif
        if let revision, try DownloadIdentity(file) != revision { throw CocoaError(.fileReadNoPermission) }
        return file
    }

    /// Whether this receipt can offer a new, explicit Preview request.
    var canPreview: Bool { revision != nil && !caution && (name as NSString).pathExtension.lowercased() == "pdf" }

    /// Rechecks the delivered file and PDF header immediately before handing it to Preview.
    ///
    /// - Returns: A verified PDF with its original quarantine.
    /// - Throws: A file error for a changed, missing or ineligible file.
    @concurrent func verifiedPDF() async throws -> URL {
        guard canPreview else { throw CocoaError(.fileReadNoPermission) }
        let url = try await verified()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard try handle.read(upToCount: 5) == Data("%PDF-".utf8), try DownloadIdentity(url) == revision
        else { throw CocoaError(.fileReadCorruptFile) }
        return url
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { receipt in
            let file = try await receipt.verified()
            return SentTransferredFile(file, allowAccessingOriginalFile: false)
        }
    }
}
