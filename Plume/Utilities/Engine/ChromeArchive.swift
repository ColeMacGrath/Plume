import Compression
import Foundation

/// The files inside a verified ``ChromePackage``, listed and checked before anything is written.
///
/// Reads the small part of the ZIP format that extension packages use. It refuses encryption, links, names that
/// leave the folder and anything over the limits, so a hostile package can’t fill the disk or reach other files.
nonisolated struct ChromeArchive: Sendable {
    /// The reason an archive was refused.
    enum Failure: Error {
        /// Damaged, ambiguous or using a feature that packages don’t need.
        case malformed
        /// More files or bytes than Plume unpacks.
        case tooLarge
    }

    /// One regular file inside the archive.
    struct Entry: Sendable {
        /// The checked path, relative to the extension’s folder.
        let path: String
        /// The size after unpacking.
        let size: Int
        fileprivate let content: Range<Int>
        fileprivate let compressed: Bool
    }

    /// Every file to unpack, in archive order.
    let entries: [Entry]

    /// The most files Plume unpacks from one package.
    static let maximumFiles = 16_384
    /// The most bytes Plume unpacks from one package.
    static let maximumBytes = 512 << 20

    private let data: Data

    /// Lists an archive without unpacking it.
    ///
    /// - Parameter data: The signed archive from a ``ChromePackage``.
    /// - Throws: ``Failure`` unless every entry is a plain file or folder with a safe, unique name.
    init(_ data: Data) throws {
        let data = data.startIndex == 0 ? data : Data(data)
        // The closing record sits at the end, before a comment of at most 65,535 bytes. The first match from
        // the end must also end exactly at the end of the file, or two readers could see different files.
        let floor = max(0, data.count - 22 - 65_535)
        var end = data.count - 22
        while end >= floor, try Self.number(data, end, 4) != 0x0605_4b50 { end -= 1 }
        guard end >= floor, end >= 0, end + 22 + (try Self.number(data, end + 20, 2)) == data.count,
            try Self.number(data, end + 4, 4) == 0
        else { throw Failure.malformed }
        let count = try Self.number(data, end + 10, 2)
        guard count == (try Self.number(data, end + 8, 2)), count > 0 else { throw Failure.malformed }
        guard count <= Self.maximumFiles else { throw Failure.tooLarge }

        var cursor = try Self.number(data, end + 16, 4)
        guard cursor + (try Self.number(data, end + 12, 4)) == end else { throw Failure.malformed }
        var found: [Entry] = []
        var names: Set<String> = []
        var folders: Set<String> = []
        var total = 0
        for _ in 0..<count {
            guard try Self.number(data, cursor, 4) == 0x0201_4b50 else { throw Failure.malformed }
            let flags = try Self.number(data, cursor + 8, 2)
            let method = try Self.number(data, cursor + 10, 2)
            let packed = try Self.number(data, cursor + 20, 4)
            let size = try Self.number(data, cursor + 24, 4)
            let length = try Self.number(data, cursor + 28, 2)
            let extra = try Self.number(data, cursor + 30, 2)
            let comment = try Self.number(data, cursor + 32, 2)
            let mode = try Self.number(data, cursor + 38, 4) >> 16
            let local = try Self.number(data, cursor + 42, 4)
            let next = cursor + 46 + length + extra + comment
            // Bit 0 marks encryption. A Unix mode names links and devices, and zero means none was recorded.
            guard next <= end, flags & 1 == 0, method == 0 || method == 8,
                [0, 0o100_000, 0o040_000].contains(mode & 0o170_000),
                let name = String(validating: data[(cursor + 46)..<(cursor + 46 + length)], as: UTF8.self)
            else { throw Failure.malformed }
            let record = cursor
            cursor = next

            let folder = name.hasSuffix("/")
            let path = folder ? String(name.dropLast()) : name
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard Self.isSafe(parts) else { throw Failure.malformed }
            // Mac volumes usually ignore case, so names that differ only by case would replace each other.
            let plain = path.precomposedStringWithCanonicalMapping.lowercased()
            if folder {
                guard size == 0, !names.contains(plain) else { throw Failure.malformed }
                folders.insert(plain)
                continue
            }
            guard names.insert(plain).inserted, !folders.contains(plain) else { throw Failure.malformed }
            var parent = plain[...]
            while let slash = parent.lastIndex(of: "/") {
                parent = parent[..<slash]
                folders.insert(String(parent))
            }

            // Each file carries a second record. Another reader could use that one, so both must agree.
            let title = local + 30..<local + 30 + length
            guard try Self.number(data, local, 4) == 0x0403_4b50, try Self.number(data, local + 8, 2) == method,
                try Self.number(data, local + 26, 2) == length, title.upperBound <= end,
                data[title].elementsEqual(data[(record + 46)..<(record + 46 + length)])
            else { throw Failure.malformed }
            let start = title.upperBound + (try Self.number(data, local + 28, 2))
            guard start + packed <= end, method == 8 || packed == size else { throw Failure.malformed }
            total += size
            guard total <= Self.maximumBytes else { throw Failure.tooLarge }
            // Chromium writes its own rule indexes here and doesn’t need the store’s copy.
            if parts.first?.lowercased() == "_metadata" { continue }
            found.append(Entry(path: path, size: size, content: start..<(start + packed), compressed: method == 8))
        }
        guard cursor == end, names.isDisjoint(with: folders) else { throw Failure.malformed }
        entries = found
        self.data = data
    }

    /// Unpacks every file.
    ///
    /// Call it off the main actor, because it writes the whole extension to disk.
    ///
    /// - Parameter folder: An empty folder that only Plume uses.
    /// - Throws: ``Failure`` when a file doesn’t have the size it claims, or a file system error.
    func extract(to folder: URL) throws {
        for entry in entries {
            try Task.checkCancellation()
            let file = folder.appending(path: entry.path, directoryHint: .notDirectory)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
                throw Failure.malformed
            }
            try Data().write(to: file, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try read(entry) { try handle.write(contentsOf: $0) }
        }
    }

    /// Unpacks one small file without writing it anywhere.
    ///
    /// - Parameters:
    ///   - path: The file’s exact name in the archive.
    ///   - limit: The most bytes to accept.
    /// - Returns: The whole file.
    /// - Throws: ``Failure`` when the file is missing, too large or doesn’t have the size it claims.
    func contents(of path: String, limit: Int) throws -> Data {
        guard let entry = entries.first(where: { $0.path == path }) else { throw Failure.malformed }
        guard entry.size <= limit else { throw Failure.tooLarge }
        var data = Data()
        try read(entry) { data += $0 }
        return data
    }

    private func read(_ entry: Entry, _ body: (Data) throws -> Void) throws {
        guard entry.compressed else { return try body(data[entry.content]) }
        var position = entry.content.lowerBound
        let filter = try InputFilter(.decompress, using: .zlib) { count -> Data? in
            let next = min(position + count, entry.content.upperBound)
            defer { position = next }
            return position < next ? data[position..<next] : nil
        }
        // Asking for one more byte than promised finds a file that unpacks to more.
        var remaining = entry.size + 1
        while remaining > 0, let block = try filter.readData(ofLength: min(remaining, 1 << 18)), !block.isEmpty {
            remaining -= block.count
            guard remaining > 0 else { throw Failure.malformed }
            try body(block)
        }
        guard remaining == 1 else { throw Failure.malformed }
    }

    private static func isSafe(_ parts: [Substring]) -> Bool {
        parts.count <= 32
            && parts.allSatisfy { part in
                !part.isEmpty && part != "." && part != ".." && part.utf8.count <= 255
                    && !part.unicodeScalars.contains { $0.value < 32 || $0 == "\\" || $0 == ":" || $0.value == 127 }
            }
    }

    // Little-endian numbers of two or four bytes.
    private static func number(_ data: Data, _ offset: Int, _ count: Int) throws -> Int {
        guard offset >= 0, offset + count <= data.count else { throw Failure.malformed }
        return data[offset..<(offset + count)].reversed().reduce(0) { $0 << 8 | Int($1) }
    }
}
