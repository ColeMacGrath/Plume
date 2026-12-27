import Foundation
import Testing
@testable import Plume

/// iPhone and iPad keep every download in Plume’s own folder in Files.
struct FilesFolderTests {
    private func staged(_ name: String, _ text: String, in files: DownloadFiles) async throws -> URL {
        let url = try await files.prepare(name, mime: "text/plain")
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        _ = try await files.seal(url)
        return url
    }

    @Test func `Two files with one name both stay, and their receipts survive an update`() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = DownloadFiles(root: root)
        // A name of its own, because this is the app’s real folder in the simulator.
        let name = "plume-test-" + UUID().uuidString + ".txt"
        var delivered: [URL] = []
        defer { for file in delivered { try? FileManager.default.removeItem(at: file) } }
        for text in ["first", "second"] {
            let source = try await staged(name, text, in: files)
            delivered.append(try await DownloadLocation.place(source, in: DownloadLocation.systemDownloads))
        }
        #expect(Set(delivered).count == 2 && delivered[0].lastPathComponent == name)
        #expect(try delivered.map { try String(contentsOf: $0, encoding: .utf8) } == ["first", "second"])
        let receipt = try #require(
            DownloadReceipt(id: UUID(), delivered: delivered[1], site: "birds.example", caution: false))
        let saved = try JSONEncoder().encode(receipt)
        // An update moves the app’s container, so no absolute path may be saved.
        #expect(!String(decoding: saved, as: UTF8.self).contains("Application"))
        let read = try JSONDecoder().decode(DownloadReceipt.self, from: saved)
        #expect(try await read.verified().standardizedFileURL == delivered[1].standardizedFileURL)
        try Data("changed".utf8).write(to: delivered[1])
        await #expect(throws: (any Error).self) { try await read.verified() }
    }

    @Test func `A receipt can’t point outside the folder`() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(DownloadReceipt(id: UUID(), delivered: file, site: "birds.example", caution: false) == nil)
    }
}
