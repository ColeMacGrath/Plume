#if os(macOS)
    import AppKit
    import Security
    import UniformTypeIdentifiers
#endif
import Foundation

/// Native print and save panel choices, restricted to capabilities in the running signature.
enum PageOutput {
    #if os(macOS)
        /// Whether the app sandbox permits printing.
        static let printing = granted("com.apple.security.print")
        /// Whether an explicitly selected PDF can be written through AppKit.
        static let saving = printing && granted("com.apple.security.files.user-selected.read-write")

        private static func granted(_ name: String) -> Bool {
            guard let task = SecTaskCreateFromSelf(nil) else { return false }
            return SecTaskCopyValueForEntitlement(task, name as CFString, nil) as? Bool == true
        }
    #else
        /// The system print panel needs no permission here.
        static let printing = true
        /// The print panel saves a PDF itself, so there is no separate command.
        static let saving = false
    #endif

    /// Derives a link from the committed secure document without a query, fragment or typed draft.
    ///
    /// - Parameter location: The current transport evidence.
    /// - Returns: The cleaned address, absent for an unsafe or local page.
    static func link(_ location: PageLocation) -> URL? {
        guard case .web(let address, true) = location, address.url.scheme?.lowercased() == "https",
            var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false)
        else { return nil }
        let path = parts.percentEncodedPath
        parts.percentEncodedQuery = nil
        parts.percentEncodedFragment = nil
        guard let result = parts.url, let checked = WebAddress(result), checked.authority == address.authority,
            parts.percentEncodedPath == path
        else { return nil }
        return result
    }

    #if os(macOS)
        /// Asks the person for one PDF destination with no website-provided default name.
        ///
        /// - Parameter window: The document's key window.
        /// - Returns: The selected URL, absent on refusal. The caller ends the security scope.
        static func destination(in window: NSWindow) async -> URL? {
            guard saving, window.isKeyWindow, window.attachedSheet == nil else { return nil }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = "Plume.pdf"
            let response = await withTaskCancellationHandler {
                await panel.beginSheetModal(for: window)
            } onCancel: {
                Task { @MainActor [weak panel] in panel?.cancel(nil) }
            }
            guard response == .OK, let file = panel.url else { return nil }
            guard file.isFileURL, file.pathExtension.lowercased() == "pdf" else {
                file.stopAccessingSecurityScopedResource()
                return nil
            }
            return file
        }
    #endif
}
