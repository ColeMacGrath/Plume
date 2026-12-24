import Foundation
import XPC

/// One picker decision.
///
/// CEF receives descriptors for private copies and never receives source paths.
nonisolated final class ChromiumUpload: Sendable {
    /// One private copy, and what it was when Plume finished writing it.
    private struct Copy: Sendable {
        let path: String
        let device: dev_t
        let file: ino_t
    }

    private let root: SessionDirectory
    private let files: [Copy]

    /// Counts against the document's total upload budget until it closes.
    let byteCount: Int64

    private init(root: SessionDirectory, files: [Copy], byteCount: Int64) {
        self.byteCount = byteCount
        self.root = root
        self.files = files
    }

    /// Opens the selected files while the panel's temporary scopes are still held.
    ///
    /// - Parameter urls: The files the user just approved for the current document.
    /// - Returns: Read-only handles and safe display names, or nil for a link or special file.
    static func capture(_ urls: [URL]) -> [(String, FileHandle)]? {
        guard (1...64).contains(urls.count) else { return nil }
        var inputs: [(String, FileHandle)] = []
        for url in urls {
            let name = url.lastPathComponent
            guard url.isFileURL, name != ".", name != "..", !name.isEmpty, name.utf8.count <= 255,
                !name.contains("/"), !name.contains(":"),
                name.rangeOfCharacter(from: .controlCharacters) == nil
            else { return nil }
            let fd = unsafe open(url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard unsafe fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            inputs.append((name, handle))
        }
        return inputs
    }

    /// Makes a bounded snapshot for the path-only Chromium picker on a worker executor.
    ///
    /// - Parameters:
    ///   - inputs: Read-only panel descriptors.
    ///   - page: Random page UUID used to scope the temporary directory.
    ///   - budget: Remaining snapshot capacity for this document.
    /// - Returns: The selection retained until document replacement.
    /// - Throws: A file or cancellation error. Partial copies are removed together.
    @concurrent static func prepare(_ inputs: [(String, FileHandle)], page: String, budget: Int64) async throws
        -> ChromiumUpload
    {
        let root = try SessionDirectory(upload: page)
        let manager = FileManager.default
        var outputs: [Copy] = []
        defer { withExtendedLifetime(root) {} }
        var remaining = budget
        for (name, input) in inputs {
            try Task.checkCancellation()
            let directory = root.url.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try manager.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let file = directory.appending(path: name, directoryHint: .notDirectory)
            let path = file.path(percentEncoded: false)
            var initial = stat()
            guard unsafe fstat(input.fileDescriptor, &initial) == 0, (0...remaining).contains(initial.st_size)
            else { throw CocoaError(.fileReadTooLarge) }
            remaining -= initial.st_size
            // A data-only copy avoids propagating unrelated extended attributes or source permissions.
            let fd = unsafe open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var bytes = initial.st_size
            while bytes > 0 {
                try Task.checkCancellation()
                guard let block = try input.read(upToCount: min(Int(bytes), 1 << 20)), !block.isEmpty
                else { throw CocoaError(.fileReadCorruptFile) }
                try output.write(contentsOf: block)
                bytes -= Int64(block.count)
            }
            var copy = stat()
            guard unsafe fstat(fd, &copy) == 0 else { throw CocoaError(.fileWriteUnknown) }
            try output.close()
            var final = stat()
            guard unsafe fstat(input.fileDescriptor, &final) == 0, final.st_size == initial.st_size,
                final.st_mtimespec.tv_sec == initial.st_mtimespec.tv_sec,
                final.st_mtimespec.tv_nsec == initial.st_mtimespec.tv_nsec
            else { throw CocoaError(.fileReadCorruptFile) }
            outputs.append(Copy(path: path, device: copy.st_dev, file: copy.st_ino))
        }
        return ChromiumUpload(root: root, files: outputs, byteCount: budget - remaining)
    }

    /// Exports only the snapshots to this operation's authenticated XPC reply.
    ///
    /// The files open only for this call, so a page with many uploads can’t use up the app’s open files.
    ///
    /// - Parameter message: The approved file picker reply for this page.
    func attach(to message: inout XPCDictionary) {
        let list = xpc_array_create_empty()
        for file in files {
            let fd = unsafe open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            defer { if fd >= 0 { close(fd) } }
            var info = stat()
            guard fd >= 0, unsafe fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                info.st_dev == file.device, info.st_ino == file.file, let reference = xpc_fd_create(fd)
            else {
                message["accept"] = false
                return
            }
            xpc_array_append_value(list, reference)
        }
        message[ChromiumMessage.files] = XPCArray(list)
    }
}
