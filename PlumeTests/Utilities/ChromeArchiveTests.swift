import Foundation
import Testing

@testable import Plume

/// Builds small archives by hand, so each test can break exactly one rule.
struct ChromeArchiveTests {
    /// One file and the parts of its record that a test can falsify.
    struct Item {
        var name: String
        var body = Data()
        var mode = 0o100_644
        var flags = 0
        var claimed: Int?
        var compressed = true
    }

    /// Writes a ZIP file.
    ///
    /// - Parameters:
    ///   - items: Its files, in order.
    ///   - comment: Bytes that follow the closing record.
    /// - Returns: The archive.
    /// - Throws: An error if a file can’t be compressed.
    static func zip(_ items: [Item], comment: Data = Data()) throws -> Data {
        func little(_ value: Int, _ count: Int) -> Data {
            Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }
        var files = Data()
        var records = Data()
        for item in items {
            let deflated = item.compressed && !item.body.isEmpty
            let packed = deflated ? try (item.body as NSData).compressed(using: .zlib) as Data : item.body
            let name = Data(item.name.utf8)
            var shared = little(item.flags, 2) + little(deflated ? 8 : 0, 2) + little(0, 8)
            shared += little(packed.count, 4) + little(item.claimed ?? item.body.count, 4) + little(name.count, 2)
            shared += little(0, 2)
            records += little(0x0201_4b50, 4) + little(20, 2) + little(20, 2) + shared + little(0, 6)
            records += little(item.mode << 16, 4) + little(files.count, 4) + name
            files += little(0x0403_4b50, 4) + little(20, 2) + shared + name + packed
        }
        let end =
            little(0x0605_4b50, 4) + little(0, 4) + little(items.count, 2) + little(items.count, 2)
            + little(records.count, 4) + little(files.count, 4) + little(comment.count, 2)
        return files + records + end + comment
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func unpacksStoredAndCompressedFiles() throws {
        let long = Data(String(repeating: "tide pools and ferns ", count: 40_000).utf8)
        let archive = try ChromeArchive(
            Self.zip(
                [
                    Item(name: "js/", mode: 0o040_755), Item(name: "js/worker.js", body: long),
                    Item(name: "manifest.json", body: Data("{}".utf8), compressed: false),
                    Item(name: "empty.css"), Item(name: "_metadata/verified_contents.json", body: Data("[]".utf8)),
                ], comment: Data("signed".utf8)))
        #expect(archive.entries.map(\.path) == ["js/worker.js", "manifest.json", "empty.css"])
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try archive.extract(to: folder)
        #expect(try Data(contentsOf: folder.appending(path: "js/worker.js")) == long)
        #expect(try Data(contentsOf: folder.appending(path: "manifest.json")) == Data("{}".utf8))
        #expect(try Data(contentsOf: folder.appending(path: "empty.css")).isEmpty)
        // A second copy would replace files that the first one already checked.
        #expect(throws: ChromeArchive.Failure.self) { try archive.extract(to: folder) }
    }

    @Test(arguments: [
        "../outside.js", "/outside.js", "js//worker.js", "js/./worker.js", "js\\worker.js", "js/../../worker.js", "",
        "bell\u{7}.js", "drive:worker.js",
    ])
    func refusesUnsafeNames(name: String) throws {
        let data = try Self.zip([Item(name: name, body: Data("1".utf8))])
        #expect(throws: ChromeArchive.Failure.self) { try ChromeArchive(data) }
    }

    @Test func refusesLinksSecretsAndCollisions() throws {
        let body = Data("1".utf8)
        for items in [
            [Item(name: "link.js", body: body, mode: 0o120_777)],
            [Item(name: "device.js", body: body, mode: 0o020_644)],
            [Item(name: "locked.js", body: body, flags: 1)],
            [Item(name: "Worker.js", body: body), Item(name: "worker.js", body: body)],
            [Item(name: "js", body: body), Item(name: "js/worker.js", body: body)],
            [Item(name: "js/worker.js", body: body), Item(name: "js", body: body)],
        ] {
            let data = try Self.zip(items)
            #expect(throws: ChromeArchive.Failure.self) { try ChromeArchive(data) }
        }
    }

    /// Chromium reads its own rule indexes from this folder, on a disk that ignores case.
    @Test(arguments: ["_Metadata/generated.json", "_METADATA/a/b.json"])
    func leavesOutChromiumsFolder(name: String) throws {
        let archive = try ChromeArchive(Self.zip([Item(name: name, body: Data("1".utf8)), Item(name: "a.js")]))
        #expect(archive.entries.map(\.path) == ["a.js"])
    }

    /// Another reader could unpack the name beside the file instead of the listed one.
    @Test func refusesTwoNamesForOneFile() throws {
        var data = try Self.zip([Item(name: "worker.js", body: Data("fern".utf8))])
        let first = try #require(data.firstRange(of: Data("worker.js".utf8)))
        data.replaceSubrange(first, with: Data("wicked.js".utf8))
        #expect(throws: ChromeArchive.Failure.malformed) { try ChromeArchive(data) }
    }

    @Test func refusesDamage() throws {
        let data = try Self.zip([Item(name: "worker.js", body: Data("fern".utf8))])
        for broken in [Data(), Data([0x50]), data.dropLast(), data + Data([0]), data.dropFirst(4)] {
            #expect(throws: ChromeArchive.Failure.self) { try ChromeArchive(Data(broken)) }
        }
    }

    @Test(arguments: [3, 5]) func refusesFalseSizes(claimed: Int) throws {
        let archive = try ChromeArchive(
            Self.zip([Item(name: "worker.js", body: Data("fern".utf8), claimed: claimed)]))
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: (any Error).self) { try archive.extract(to: folder) }
    }

    @Test func refusesTooMuch() throws {
        let data = try Self.zip([
            Item(name: "worker.js", body: Data("fern".utf8), claimed: ChromeArchive.maximumBytes + 1)
        ])
        #expect(throws: ChromeArchive.Failure.tooLarge) { try ChromeArchive(data) }
    }
}
