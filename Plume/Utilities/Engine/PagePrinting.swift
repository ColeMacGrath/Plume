import PDFKit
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

    /// Checks a finished PDF and saves a copy where the person chose, without interpreting it.
    ///
    /// - Parameters:
    ///   - source: The engine's file in Plume's private folder.
    ///   - file: The destination from the save panel, or nil to only read the document.
    /// - Returns: The document's bytes, or nil if the file isn't an ordinary PDF or couldn't be saved.
    @concurrent static func finished(_ source: URL, file: URL?) async -> Data? {
        let fd = unsafe open(source.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard unsafe fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
            info.st_uid == geteuid(), (5...536_870_912).contains(info.st_size),
            // The file may still grow or shrink, so exactly the size that was checked counts.
            let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == Int(info.st_size),
            data.starts(with: Data("%PDF-".utf8))
        else { return nil }
        guard let file else { return data }
        guard file.isFileURL, file.pathExtension.lowercased() == "pdf", !Task.isCancelled,
            (try? data.write(to: file, options: .atomic)) != nil
        else { return nil }
        return data
    }

    /// Creates the print panel's operation for a document Chromium has already laid out.
    ///
    /// - Parameter data: A checked PDF.
    /// - Returns: A native print operation, or nil when macOS can't read the document.
    static func operation(_ data: Data) -> NSPrintOperation? {
        guard let document = PDFDocument(data: data), document.pageCount > 0,
            let info = NSPrintInfo.shared.copy() as? NSPrintInfo
        else { return nil }
        return document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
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
