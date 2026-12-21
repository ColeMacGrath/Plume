import CoreTransferable
import Foundation
import UniformTypeIdentifiers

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

    /// Reconstructs a receipt from a target under the current download root.
    ///
    /// - Parameters:
    ///   - url: The quarantined destination.
    ///   - site: The original server.
    ///   - caution: Whether the file could be active content.
    init?(url: URL, site: String, caution: Bool) {
        guard let directory = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent) else { return nil }
        id = directory
        name = url.lastPathComponent
        folder = nil
        self.site = site
        self.caution = caution
        guard destination == url else { return nil }
    }

    /// Records a file delivered from its staging directory to a folder the person chose.
    ///
    /// - Parameters:
    ///   - id: The staging directory identifier of the original transfer.
    ///   - url: The delivered, quarantined file.
    ///   - site: The original server.
    ///   - caution: Whether the file could be active content.
    init?(id: UUID, delivered url: URL, site: String, caution: Bool) {
        self.id = id
        name = url.lastPathComponent
        folder = url.deletingLastPathComponent().path(percentEncoded: false)
        self.site = site
        self.caution = caution
        guard destination?.standardizedFileURL == url.standardizedFileURL else { return nil }
    }

    /// A validated location, absent for a malformed receipt.
    var destination: URL? {
        guard DownloadFiles.valid(name),
            site.utf8.count <= 260, let server = URL(string: "https://" + site, encodingInvalidCharacters: false),
            WebAddress(server)?.authority == site
        else { return nil }
        guard let folder else {
            return DownloadFiles.directory.appending(path: id.uuidString, directoryHint: .isDirectory)
                .appending(path: name, directoryHint: .notDirectory)
        }
        let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
        guard folder.hasPrefix("/"), folder.utf8.count <= 1024,
            !parts.contains(where: { $0 == ".." || $0 == "." }),
            folder.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control })
        else { return nil }
        return URL(filePath: folder, directoryHint: .isDirectory).appending(path: name, directoryHint: .notDirectory)
    }

    /// Checks the saved location again without adding a missing quarantine mark.
    ///
    /// - Returns: A regular, quarantined file at the recorded location.
    /// - Throws: A read error for a missing or substituted target.
    @concurrent func verified() async throws -> URL {
        guard let file = destination else { throw CocoaError(.fileReadInvalidFileName) }
        let folders = folder == nil ? [DownloadFiles.directory, file.deletingLastPathComponent()] : []
        for folder in folders {
            let values = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard values.isDirectory == true, values.isSymbolicLink == false else {
                throw CocoaError(.fileReadNoPermission)
            }
        }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .quarantinePropertiesKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false, info.quarantineProperties?.isEmpty == false
        else { throw CocoaError(.fileReadNoPermission) }
        return file
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { receipt in
            let file = try await receipt.verified()
            return SentTransferredFile(file, allowAccessingOriginalFile: false)
        }
    }
}
