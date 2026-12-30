#if os(macOS)
    import CoreServices
#endif
import Foundation
import UniformTypeIdentifiers

/// The one owner of every rule about files that come from websites.
///
/// Both engines, the downloads list and dragged pictures ask here, so no path can have looser rules than another. It
/// decides and marks. ``DownloadFiles`` moves the files.
nonisolated enum DownloadPolicy {
    /// The only directory used for downloads outside isolated tests.
    static var directory: URL {
        #if DEBUG
            // What an offline test saves goes where the system cleans up.
            if CommandLine.arguments.contains("-uitest-article") || CommandLine.arguments.contains("-preview-arrival") {
                return URL.temporaryDirectory.appending(path: "Test downloads", directoryHint: .isDirectory)
            }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Downloads", directoryHint: .isDirectory)
    }

    /// Whether transfers may write below this folder.
    ///
    /// - Parameter folder: The parent of a transfer’s own directory.
    /// - Returns: True for the app’s download storage and for the temporary folder of a private window.
    static func isStaging(_ folder: URL) -> Bool {
        folder.standardizedFileURL == directory.standardizedFileURL || SessionDirectory.isForDownloads(folder)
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
        // Cleaning a name can bring a hidden ending back, so the saved name counts as well.
        return [suggestion, name(suggestion, mime: mime)].contains { text in
            text.lowercased().split(separator: ".").dropFirst().contains {
                let part = $0.trimmingCharacters(in: .whitespaces)
                return programs.contains(part) || documents.contains(part)
            }
        }
    }

    /// Endings of apps, installers, scripts, disk images, settings and shortcuts to other places.
    private static let programs: Set<String> = [
        "action", "app", "appex", "applescript", "bash", "bat", "bundle", "cmd", "com", "command", "configprofile",
        "crx", "csh", "definition", "dmg", "dylib", "exe", "fileloc", "fish", "inetloc", "iso", "jar", "js", "jse",
        "jxa", "kext", "ksh", "mobileconfig", "mpkg", "msi", "osascript", "osax", "pkg", "pl", "plugin", "prefpane",
        "provisionprofile", "ps1", "py", "qlgenerator", "rb", "safariextz", "saver", "scpt", "scptd", "service", "sh",
        "shortcut", "sparsebundle", "sparseimage", "systemextension", "tcsh", "terminal", "tool", "udif", "url", "vbs",
        "webloc", "workflow", "xip", "xpc", "xpi", "zsh",
    ]

    /// Endings of documents that can hold scripts but open in a viewer.
    private static let documents: Set<String> = ["htm", "html", "shtml", "svg", "svgz", "webarchive", "xht", "xhtml"]

    /// Type claims of apps, installers, scripts, disk images and settings.
    ///
    /// Mac and iPhone don’t recognize the same types, so the answer never depends on the system alone.
    private static let programTypes: Set<String> = [
        "application/java-archive", "application/javascript", "application/vnd.apple.installer+xml",
        "application/vnd.microsoft.portable-executable", "application/x-apple-aspen-config",
        "application/x-apple-diskimage", "application/x-bat", "application/x-chrome-extension", "application/x-csh",
        "application/x-executable", "application/x-iso9660-image", "application/x-java-archive",
        "application/x-javascript", "application/x-mach-binary", "application/x-msdos-program",
        "application/x-msdownload", "application/x-msi", "application/x-newton-compatible-pkg", "application/x-perl",
        "application/x-python-code", "application/x-ruby", "application/x-sh", "application/x-sharedlib",
        "application/x-shellscript", "application/x-xar", "application/x-xpinstall", "text/javascript", "text/x-perl",
        "text/x-python", "text/x-ruby", "text/x-sh", "text/x-shellscript",
    ]

    /// Whether opening a file with this name can run or install something.
    ///
    /// - Parameter name: The name of a saved file.
    /// - Returns: False for documents, pictures and archives, which need another step first.
    static func runsCode(_ name: String) -> Bool {
        programs.contains((name as NSString).pathExtension.lowercased())
    }

    /// Whether a file must be asked about even on a site that a person trusts.
    ///
    /// Anything that can run or install something counts, under any part of its name, and so does a file whose kind is
    /// unknown.
    ///
    /// - Parameters:
    ///   - suggestion: The original name supplied by the website, or nil when it sent none.
    ///   - mime: The untrusted type claim.
    /// - Returns: False only for a name with a recognizable, harmless ending.
    static func needsQuestion(_ suggestion: String?, mime: String?) -> Bool {
        guard let suggestion, suggestion.utf8.count <= 256 else { return true }
        let saved = name(suggestion, mime: mime)
        guard !(saved as NSString).pathExtension.isEmpty else { return true }
        // Cleaning a name can bring a hidden ending back, so the saved name counts as well.
        let endings = [suggestion, saved].flatMap { $0.lowercased().split(separator: ".").dropFirst() }
        if endings.contains(where: { programs.contains($0.trimmingCharacters(in: .whitespaces)) }) { return true }
        guard let claim = mime?.lowercased().split(separator: ";").first?.trimmingCharacters(in: .whitespaces) else {
            return false
        }
        if programTypes.contains(claim) { return true }
        guard let type = UTType(mimeType: claim) else { return false }
        return [.executable, .script, .diskImage].contains { type.conforms(to: $0) }
    }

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
        while stem.utf8.count > budget || stem.hasSuffix(".") || stem.hasSuffix(" ") { stem.removeLast() }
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
            return program(try handle.read(upToCount: 4) ?? Data())
        } catch { return true }
    }

    /// Recognizes programs, scripts and installers by their first four bytes.
    ///
    /// - Parameter start: The start of a file.
    /// - Returns: Whether macOS or another system could run it.
    static func program(_ start: Data) -> Bool {
        // “#!” starts a script and “MZ” a Windows program.
        if start.starts(with: Data("#!".utf8)) || start.starts(with: Data("MZ".utf8)) { return true }
        guard start.count == 4 else { return false }
        if [Data("\u{7F}ELF".utf8), Data("xar!".utf8), Data("Fasd".utf8)].contains(start) { return true }
        let value = start.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // Mac programs for one or several processors, in either byte order.
        let mac: [UInt32] = [0xFEED_FACE, 0xFEED_FACF, 0xCAFE_BABE, 0xCAFE_BABF]
        return mac.contains(value) || mac.contains(value.byteSwapped)
    }

    #if os(macOS)
        /// Marks a file as downloaded, so macOS checks it before anything in it runs.
        ///
        /// Keeps a mark that is already there. The sandbox sets one on every file Plume writes.
        ///
        /// - Parameter url: A regular file.
        /// - Throws: A file error when the mark can’t be written and read back.
        static func quarantine(_ url: URL) throws {
            func marked() throws -> Bool {
                // A new URL has no remembered values.
                let fresh = URL(filePath: url.path(percentEncoded: false))
                return try fresh.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty
                    == false
            }
            if try marked() { return }
            var target = url
            var mark = URLResourceValues()
            mark.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
            try target.setResourceValues(mark)
            guard try marked() else { throw CocoaError(.fileWriteUnknown) }
        }
    #else
        /// Does nothing, because iOS and iPadOS never run a downloaded file and have no such mark.
        ///
        /// - Parameter url: A regular file.
        /// - Throws: A file error when the mark can’t be written.
        static func quarantine(_ url: URL) throws {}
    #endif
}
