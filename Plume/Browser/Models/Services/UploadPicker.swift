import AppKit

/// The system file picker for a website when selected-file access is available.
enum UploadPicker {
    /// Requests files from a system sheet without exposing the containing folder.
    ///
    /// - Parameters:
    ///   - window: The website's window.
    ///   - site: The verified receiving authority.
    ///   - multiple: Whether the control supports several files.
    /// - Returns: The confirmed selection, or nil on cancellation or invalid input.
    static func choose(in window: NSWindow, site: String, multiple: Bool) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Share selected files with \(site)?")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = multiple
        guard await panel.beginSheetModal(for: window) == .OK else { return nil }
        return await validate(panel.urls, multiple: multiple)
    }

    /// Rejects an invalid selection as a whole without expanding any item.
    ///
    /// - Parameters:
    ///   - urls: The URLs returned by the system after confirmation.
    ///   - multiple: Whether the control supports several files.
    /// - Returns: The original selection of regular files or nil.
    @concurrent static func validate(_ urls: [URL], multiple: Bool) async -> [URL]? {
        guard !urls.isEmpty, multiple || urls.count == 1 else { return nil }
        for url in urls {
            guard !Task.isCancelled, url.isFileURL,
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]),
                values.isRegularFile == true, values.isSymbolicLink == false, values.isAliasFile == false
            else { return nil }
        }
        return urls
    }
}
