import AppKit

/// The system file picker for a website when selected-file access is available.
enum UploadPicker {
    /// Requests files from a system sheet without exposing the containing folder.
    ///
    /// - Parameters:
    ///   - window: The website's window.
    ///   - site: The verified receiving authority.
    ///   - multiple: Whether the control supports several files.
    /// - Returns: The confirmed selection with active read scopes for the caller to release, or nil on cancellation or invalid input.
    static func choose(in window: NSWindow, site: String, multiple: Bool) async -> [URL]? {
        guard !Task.isCancelled, window.isKeyWindow, window.attachedSheet == nil else { return nil }
        let panel = NSOpenPanel()
        panel.message = String(localized: "Share selected files with \(site)?")
        panel.prompt = String(localized: "Share")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        panel.allowsMultipleSelection = multiple
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-upload"),
                let directory = ProcessInfo.processInfo.environment["PLUME_TEST_PICKER"]
            {
                panel.directoryURL = URL(filePath: directory, directoryHint: .isDirectory)
            }
        #endif
        let response = await withTaskCancellationHandler {
            await panel.beginSheetModal(for: window)
        } onCancel: {
            Task { @MainActor [weak panel] in panel?.cancel(nil) }
        }
        guard response == .OK else { return nil }
        let urls = panel.urls
        guard let selection = await validate(urls, multiple: multiple) else {
            for url in urls { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        return selection
    }

    /// Rejects an invalid selection as a whole without expanding any item.
    ///
    /// - Parameters:
    ///   - urls: The URLs returned by the system after confirmation.
    ///   - multiple: Whether the control supports several files.
    /// - Returns: The original selection of regular files or nil.
    @concurrent static func validate(_ urls: [URL], multiple: Bool) async -> [URL]? {
        guard !urls.isEmpty, multiple || urls.count == 1 else { return nil }
        for var url in urls {
            guard !Task.isCancelled, url.isFileURL else { return nil }
            url.removeAllCachedResourceValues()
            guard
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]),
                values.isRegularFile == true, values.isSymbolicLink == false, values.isAliasFile == false
            else { return nil }
        }
        return urls
    }
}
