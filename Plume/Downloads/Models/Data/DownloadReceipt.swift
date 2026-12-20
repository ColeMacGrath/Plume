import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A completed download’s relative location and original server, without a request URL.
nonisolated struct DownloadReceipt: Codable, Identifiable, Transferable, Sendable {
    /// The unique directory allocated for this file.
    let id: UUID
    /// The browser-selected name inside the directory.
    let name: String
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
        self.site = site
        self.caution = caution
        guard destination == url else { return nil }
    }

    /// A validated, app-relative location, absent for a malformed receipt.
    var destination: URL? {
        guard name.utf8.count <= 89, name.first != ".", name.filter({ $0 == "." }).count == 1,
            name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }),
            let suffix = name.split(separator: ".").last,
            ["pdf", "txt", "png", "jpg", "download"].contains(String(suffix)),
            site.utf8.count <= 260, let server = URL(string: "https://" + site, encodingInvalidCharacters: false),
            WebAddress(server)?.authority == site
        else { return nil }
        return DownloadFiles.directory.appending(path: id.uuidString, directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .notDirectory)
    }

    /// Checks the original location again without adding a missing quarantine mark.
    ///
    /// - Returns: A regular, quarantined file under the download root.
    /// - Throws: A read error for a missing or substituted target.
    @concurrent func verified() async throws -> URL {
        guard let file = destination else { throw CocoaError(.fileReadInvalidFileName) }
        for folder in [DownloadFiles.directory, file.deletingLastPathComponent()] {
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
