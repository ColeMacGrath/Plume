import AppKit
import UniformTypeIdentifiers

/// Something a Chromium page lets go of, checked before another app can receive it.
///
/// Everything here is the page's own claim. Only a web address, plain text and a real picture may leave.
nonisolated struct ChromiumDragItem: Sendable {
    /// A picture's own bytes, with a type read from them rather than from the page.
    struct Picture: Sendable {
        let data: Data
        let type: UTType
        let name: String

        /// Writes the picture as a downloaded file, or leaves nothing behind.
        ///
        /// - Parameter url: A free name in the folder where the person dropped it.
        /// - Throws: A file error when the name is taken or the file can’t be marked as downloaded.
        func save(to url: URL) throws {
            try data.write(to: url, options: .withoutOverwriting)
            do { try DownloadPolicy.quarantine(url) } catch {
                try FileManager.default.removeItem(at: url)
                throw error
            }
        }
    }

    let link: WebAddress?
    let title: String?
    let text: String?
    let picture: Picture?

    /// Whether another app could use any of it.
    var isEmpty: Bool { link == nil && text == nil && picture == nil }

    /// Reads the item from a drag message.
    ///
    /// - Parameter message: The engine's message for a new drag.
    @MainActor init(_ message: ChromiumEvent) {
        link = message.url().flatMap(WebAddress.init)
        title = message.string("title", limit: ChromiumMessage.title)
        text = message.string("text", limit: ChromiumMessage.text)
        picture = message.picture.flatMap {
            Self.picture($0, named: message.string("name", limit: 255), title: message.string("title", limit: 1024))
        }
    }

    /// Accepts bytes only if they really are a picture, and gives them a matching file name.
    ///
    /// - Parameters:
    ///   - data: The file's untrusted contents.
    ///   - name: The page's suggested name.
    ///   - title: A name to fall back on.
    /// - Returns: The picture, or nil for any other kind of file.
    static func picture(_ data: Data, named name: String?, title: String?) -> Picture? {
        guard let type = pictureType(data), let suffix = type.preferredFilenameExtension else { return nil }
        let suggested = [name.map { ($0 as NSString).deletingPathExtension }, title].lazy
            .compactMap { $0.map(Self.fileName) }.first { !$0.isEmpty }
        return Picture(data: data, type: type, name: (suggested ?? String(localized: "Web page")) + "." + suffix)
    }

    /// Recognizes a picture by its first bytes, without decoding anything a page sent.
    private static func pictureType(_ data: Data) -> UTType? {
        let start = Array(data.prefix(12))
        func has(_ text: String, at offset: Int = 0) -> Bool { start.dropFirst(offset).starts(with: text.utf8) }
        if start.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if start.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if has("GIF87a") || has("GIF89a") { return .gif }
        if has("RIFF"), has("WEBP", at: 8) { return .webP }
        if has("ftypavif", at: 4) || has("ftypavis", at: 4) { return UTType("public.avif") }
        if has("BM"), isBitmap(data.prefix(18)) { return .bmp }
        return nil
    }

    /// Checks the rest of a BMP’s header, because two letters alone could start any text.
    private static func isBitmap(_ start: Data) -> Bool {
        let bytes = Array(start)
        guard bytes.count == 18 else { return false }
        func value(at offset: Int) -> UInt32 {
            bytes[offset..<offset + 4].reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }
        // Reserved bytes are zero, and only these sizes of the second header exist.
        return value(at: 6) == 0 && [12, 40, 52, 56, 64, 108, 124].contains(value(at: 14)) && value(at: 10) >= 26
    }

    /// Removes everything that could hide a file, move it to another folder or disguise its type.
    private static func fileName(_ text: String) -> String {
        // Control characters include the invisible ones that reverse a name's direction.
        let unsafe = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines)
            .union(CharacterSet(charactersIn: "/:\\"))
        let clean = text.components(separatedBy: unsafe).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return String(clean.prefix(80))
    }

    /// What the drag carries: a promised file for a picture, and a link or text for apps that prefer them.
    @MainActor func writer() -> any NSPasteboardWriting {
        if let picture { return ChromiumDragFile(self, picture: picture) }
        let item = NSPasteboardItem()
        for (type, value) in strings { item.setString(value, forType: type) }
        return item
    }

    /// The text forms of the item by pasteboard type.
    fileprivate var strings: [NSPasteboard.PasteboardType: String] {
        var values: [NSPasteboard.PasteboardType: String] = [:]
        if let link {
            values[.URL] = link.url.absoluteString
            values[NSPasteboard.PasteboardType("public.url-name")] = title ?? link.authority
        }
        values[.string] = text ?? link?.url.absoluteString
        return values
    }
}

/// Promises a dragged picture as a file, written only where the person drops it.
nonisolated private final class ChromiumDragFile: NSFilePromiseProvider {
    private let file: File
    private let strings: [NSPasteboard.PasteboardType: String]
    private let imageType: NSPasteboard.PasteboardType

    init(_ item: ChromiumDragItem, picture: ChromiumDragItem.Picture) {
        file = File(picture)
        strings = item.strings
        imageType = NSPasteboard.PasteboardType(picture.type.identifier)
        super.init()
        fileType = picture.type.identifier
        delegate = file
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [imageType] + strings.keys
    }

    override func writingOptions(
        forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard
    ) -> NSPasteboard.WritingOptions {
        type == imageType ? .promised : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == imageType { return file.picture.data }
        return strings[type] ?? super.pasteboardPropertyList(forType: type)
    }

    /// Writes the file away from the main thread.
    nonisolated private final class File: NSObject, NSFilePromiseProviderDelegate {
        let picture: ChromiumDragItem.Picture
        private let queue = OperationQueue()

        init(_ picture: ChromiumDragItem.Picture) { self.picture = picture }

        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType type: String) -> String {
            picture.name
        }

        func filePromiseProvider(
            _ provider: NSFilePromiseProvider, writePromiseTo url: URL,
            completionHandler: @escaping ((any Error)?) -> Void
        ) {
            do {
                try picture.save(to: url)
                completionHandler(nil)
            } catch { completionHandler(error) }
        }

        func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { queue }
    }
}

/// Something from another app or tab, held over a Chromium page.
enum ChromiumDrop {
    /// Files that already exist.
    case files([URL])
    /// Files that the other app writes after the drop, such as a picture from another browser.
    case promises([NSFilePromiseReceiver])
    /// A web address, text or both.
    case words(link: WebAddress?, title: String?, text: String?)

    /// The pasteboard types a page can take.
    static let types =
        [.fileURL, .URL, .string]
        + NSFilePromiseReceiver.readableDraggedTypes.map(NSPasteboard.PasteboardType.init(rawValue:))

    /// Reads a drag, refusing folders and mixed items instead of dropping part of them.
    ///
    /// - Parameter pasteboard: The drag's own pasteboard.
    init?(_ pasteboard: NSPasteboard) {
        let count = pasteboard.pasteboardItems?.count ?? 0
        guard (1...64).contains(count) else { return nil }
        if pasteboard.availableType(from: [.fileURL]) != nil {
            let found = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.data.identifier]])
            guard let files = found as? [URL], files.count == count else { return nil }
            self = .files(files)
            return
        }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
            !promises.isEmpty
        {
            guard promises.count == count else { return nil }
            self = .promises(promises)
            return
        }
        guard count == 1 else { return nil }
        let link = pasteboard.string(forType: .URL).flatMap(URL.init(string:)).flatMap(WebAddress.init)
        let text = pasteboard.string(forType: .string).flatMap {
            $0.isEmpty || $0.utf8.count > ChromiumMessage.text ? nil : $0
        }
        guard link != nil || text != nil else { return nil }
        let title = pasteboard.string(forType: NSPasteboard.PasteboardType("public.url-name"))
        self = .words(link: link, title: title.map { String($0.prefix(256)) }, text: text)
    }
}
