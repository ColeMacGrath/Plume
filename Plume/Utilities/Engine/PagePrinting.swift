import WebKit

/// Native pagination for the full document, without constructing a full-height image.
enum PagePrinting {
    // AppKit can deliver this one completion on the printing thread. Only the Boolean crosses back.
    private nonisolated final class Completion: NSObject, Sendable {
        let result: CheckedContinuation<Bool, Never>

        init(_ result: CheckedContinuation<Bool, Never>) {
            self.result = result
        }

        @objc func didRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
            result.resume(returning: success)
        }
    }

    /// Saves a paginated document while the main thread services WebKit's rendering requests.
    ///
    /// - Parameters:
    ///   - operation: An already validated save operation without a print panel.
    ///   - window: The document's original window.
    /// - Returns: True only after AppKit reports successful completion.
    static func save(_ operation: NSPrintOperation, in window: NSWindow) async -> Bool {
        guard operation.printInfo.jobDisposition == .save, !operation.showsPrintPanel else { return false }
        var callback: Completion?
        defer { withExtendedLifetime(callback) {} }
        return await withCheckedContinuation { result in
            let receiver = Completion(result)
            callback = receiver
            // The native selector requires a context argument. It carries no data.
            unsafe operation.runModal(
                for: window, delegate: receiver, didRun: #selector(Completion.didRun(_:success:contextInfo:)),
                contextInfo: nil)
        }
    }

    /// Creates an all-pages operation scoped to the system print panel or one confirmed PDF.
    ///
    /// - Parameters:
    ///   - view: The current page, still mounted in its window.
    ///   - file: An optional destination supplied by the save panel.
    /// - Returns: A native print operation or nil if the requested destination was not retained.
    static func operation(_ view: WKWebView, file: URL?) -> NSPrintOperation? {
        var attributes: [NSPrintInfo.AttributeKey: Any] = [.allPages: true]
        if let file {
            guard file.isFileURL, file.pathExtension.lowercased() == "pdf" else { return nil }
            attributes[.jobSavingURL] = file
            attributes[.jobDisposition] = NSPrintInfo.JobDisposition.save
        }
        let info = NSPrintInfo(dictionary: attributes)
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let operation = view.printOperation(with: info)
        operation.canSpawnSeparateThread = true
        if let file {
            guard operation.printInfo.jobDisposition == .save,
                operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] as? URL == file
            else { return nil }
            operation.showsPrintPanel = false
        }
        return operation
    }
}
