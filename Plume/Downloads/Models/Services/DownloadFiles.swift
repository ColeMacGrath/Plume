import AppKit
import CoreServices
import UniformTypeIdentifiers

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
    /// - Parameter url: The transfer destination.
    /// - Returns: Whether a PDF may open.
    /// - Throws: A verification or disk error.
    func seal(_ url: URL) async throws -> Bool

    /// Removes a failed file within a single transfer directory.
    ///
    /// - Parameter url: The original destination.
    /// - Throws: An error if removal would be unsafe or fails.
    func discard(_ url: URL) async throws
}

/// File operations confined to fresh directories in the app container.
nonisolated struct DownloadFiles: DownloadStorage {
    /// The only directory used for downloads outside isolated tests.
    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    }

    /// Flags disguised program extensions and any format outside the small set of recognized documents.
    ///
    /// - Parameters:
    ///   - suggestion: The original name supplied by the website.
    ///   - mime: The untrusted type claim.
    /// - Returns: Whether the original suggestion or type indicates potentially active content.
    static func caution(_ suggestion: String, mime: String?) -> Bool {
        guard suggestion.utf8.count <= 256, let mime,
            ["application/pdf", "image/jpeg", "image/png", "text/plain"].contains(mime.lowercased())
        else { return true }
        let dangerous: Set<String> = [
            "app", "pkg", "command", "sh", "zsh", "bash", "dmg", "js", "scpt", "workflow",
            "exe", "py", "jar", "bat", "com", "ps1", "tool", "applescript", "html",
        ]
        return suggestion.lowercased().split(separator: ".").dropFirst().contains { dangerous.contains(String($0)) }
    }

    /// The app's download directory, replaced by a temporary directory in tests.
    let root: URL

    /// Derives a single safe file name from an untrusted suggestion and content type.
    ///
    /// Keeps the website's readable name and its extension, such as `Plume-main.zip`, so the
    /// file opens with the right app. Path separators, colons, control and direction-changing
    /// characters are removed, a leading dot cannot hide the file, and the result fits in a
    /// single APFS component. When the suggestion has no usable extension, the content type
    /// chooses one.
    ///
    /// - Parameters:
    ///   - suggestion: An untrusted name, possibly a disguised path.
    ///   - mime: The server's content type.
    /// - Returns: A bounded, single component name. Never empty.
    static func name(_ suggestion: String, mime: String?) -> String {
        var cleaned = String.UnicodeScalarView()
        for scalar in suggestion.unicodeScalars.prefix(512) {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
                continue
            default:
                if "/\\:".unicodeScalars.contains(scalar) {
                    cleaned.append("-")
                } else if scalar.properties.isWhitespace {
                    cleaned.append(" ")
                } else {
                    cleaned.append(scalar)
                }
            }
        }
        var text = String(cleaned).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while text.hasPrefix(".") || text.hasPrefix("-") || text.hasPrefix(" ") { text.removeFirst() }
        while text.hasSuffix(".") || text.hasSuffix(" ") { text.removeLast() }
        var stem = text
        var suffix = ""
        if let dot = text.lastIndex(of: "."), dot != text.startIndex {
            let candidate = text[text.index(after: dot)...]
            if (1...16).contains(candidate.utf8.count),
                candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            {
                stem = String(text[..<dot])
                suffix = candidate.lowercased()
            }
        }
        if suffix.isEmpty { suffix = extensionFor(mime) ?? "" }
        while stem.hasSuffix(".") || stem.hasSuffix(" ") { stem.removeLast() }
        // Leave room for a duplicate counter such as " 12" and the extension.
        let budget = 200 - suffix.utf8.count
        while stem.utf8.count > budget { stem.removeLast() }
        if stem.isEmpty { stem = "Download" }
        return suffix.isEmpty ? stem : stem + "." + suffix
    }

    /// Chooses an extension when the website did not supply a usable one.
    ///
    /// - Parameter mime: The untrusted server content type.
    /// - Returns: A short ASCII extension, or nil for an unknown type.
    static func extensionFor(_ mime: String?) -> String? {
        guard let mime = mime?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces),
            !mime.isEmpty, mime != "application/octet-stream",
            let suffix = UTType(mimeType: mime)?.preferredFilenameExtension,
            (1...16).contains(suffix.utf8.count), suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return nil }
        return suffix.lowercased()
    }

    /// Checks a stored or proposed name using the same rules as ``name(_:mime:)``.
    ///
    /// - Parameter name: A single path component.
    /// - Returns: True when the component is bounded, visible and free of separators and controls.
    static func valid(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 255 && name.first != "." && name.first != " "
            && name != ".." && !name.hasSuffix(".")
            && name.unicodeScalars.allSatisfy { scalar in
                !"/\\:".unicodeScalars.contains(scalar)
                    && ![.control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned]
                        .contains(scalar.properties.generalCategory)
            }
    }

    /// Checks a small header for common program and interpreter signatures.
    ///
    /// - Parameter url: A just-sealed file.
    /// - Returns: Whether to flag a file with an unexpected format or unreadable signature.
    @concurrent static func program(_ url: URL) async -> Bool {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount: 4) ?? Data()
            return bytes.starts(with: [35, 33]) || bytes.starts(with: [77, 90])
                || bytes == Data([127, 69, 76, 70]) || bytes == Data([207, 250, 237, 254])
                || bytes == Data([202, 254, 186, 190])
        } catch { return true }
    }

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
        return folder.appending(path: Self.name(suggestion, mime: mime), directoryHint: .notDirectory)
    }

    /// Checks a completed regular file, preserving quarantine and verifying it from disk.
    ///
    /// - Parameter url: The original destination selected by the browser.
    /// - Returns: True only for a quarantined PDF with the expected header.
    /// - Throws: A file error for an unsafe destination or missing quarantine.
    @concurrent func seal(_ url: URL) async throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .quarantinePropertiesKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false,
            try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
            try url.deletingLastPathComponent().resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
            url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL
        else { throw CocoaError(.fileReadInvalidFileName) }
        if values.quarantineProperties?.isEmpty != false {
            var target = url
            var mark = URLResourceValues()
            mark.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
            try target.setResourceValues(mark)
        }
        let fresh = URL(filePath: url.path(percentEncoded: false))
        let result = try fresh.resourceValues(forKeys: [.quarantinePropertiesKey])
        guard result.quarantineProperties?.isEmpty == false else { throw CocoaError(.fileWriteUnknown) }
        guard fresh.pathExtension == "pdf" else { return false }
        let handle = try FileHandle(forReadingFrom: fresh)
        defer { try? handle.close() }
        return try handle.read(upToCount: 5) == Data("%PDF-".utf8)
    }

    @concurrent func discard(_ url: URL) async throws {
        // Read each entry from disk so a cleanup retry sees changes to the destination.
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        guard url.isFileURL, folder.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
            UUID(uuidString: folder.lastPathComponent) != nil,
            try manager.attributesOfItem(atPath: root.path(percentEncoded: false))[.type] as? FileAttributeType
                == .typeDirectory,
            try manager.attributesOfItem(atPath: folder.path(percentEncoded: false))[.type] as? FileAttributeType
                == .typeDirectory
        else { throw CocoaError(.fileWriteInvalidFileName) }
        let path = url.path(percentEncoded: false)
        do {
            let attributes = try manager.attributesOfItem(atPath: path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            try manager.removeItem(atPath: path)
        } catch CocoaError.fileNoSuchFile { return } catch CocoaError.fileReadNoSuchFile { return }
    }

    /// Opens the verified file with the system copy of Preview.
    ///
    /// - Parameter url: A completed quarantined PDF.
    /// - Throws: The workspace error if Preview cannot open.
    @MainActor static func preview(_ url: URL) async throws {
        let application = URL(filePath: "/System/Applications/Preview.app", directoryHint: .isDirectory)
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: application, configuration: .init())
    }
}
