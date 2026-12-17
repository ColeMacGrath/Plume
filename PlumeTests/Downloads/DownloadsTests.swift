import Foundation
import Testing
@testable import Plume

/// Exercises simulated transfers in unique temporary folders without opening another app.
@MainActor struct DownloadsTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    private func transport() throws -> FakeFileTransfer {
        let url = try #require(URL(string: "https://birds.example/file"))
        return FakeFileTransfer(source: try #require(WebAddress(url)))
    }

    @Test(arguments: [
        "../x", ".app", "invoice.pdf.app", "report.sh.pdf", "notes/../../test", "a\\b", "\u{202e}exe.pdf", "test:app",
        ".", "..", "a\u{0}b", String(repeating: "a", count: 300),
    ])
    func `A suggested name cannot choose its path or extension`(suggestion: String) {
        let name = DownloadFiles.name(suggestion, mime: "application/octet-stream")
        #expect(name.hasSuffix(".download"))
        #expect(name.filter { $0 == "." }.count == 1)
        #expect(name.utf8.count <= 89)
        #expect(name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })
        #expect(!name.hasPrefix("."))
    }

    @Test func `Only a click can create an item`() throws {
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.initiated = false
        model.receive(transfer)
        #expect(model.items.isEmpty)
        #expect(transfer.observer == nil)
    }

    @Test func `Pause resumes the partial file and retry makes a fresh request`() async throws {
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        transfer.cancellation = Data([1])
        await item.pause()
        #expect(item.canResume)
        #expect(item.phase == .paused)
        await item.resume()
        #expect(item.phase == .running)
        transfer.observer?.failed(resume: Data([2]))
        #expect(item.phase == .failed)
        await item.resume()
        transfer.cancellation = nil
        await item.pause()
        #expect(!item.canResume)
        #expect(item.phase == .failed)
        transfer.available = false
        await item.retry()
        #expect(item.phase == .failed)
        transfer.available = true
        await item.retry()
        #expect(item.phase == .running)
        #expect(transfer.attempts == [Data([1]), Data([2]), nil, nil])
    }

    @Test(arguments: ["pdf", "spoof", "other", "failed", "missing", "viewer"])
    func `Quarantine precedes a possible PDF open`(kind: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var opened: [URL] = []
        let model = DownloadsModel(files: DownloadFiles(root: root)) { file in
            #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
            opened.append(file)
            if kind == "viewer" { throw CocoaError(.fileReadUnknown) }
        }
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let proposed = await transfer.observer?.destination(
            name: "../../fake.pdf.app", mime: kind == "other" ? "text/plain" : "application/pdf")
        let file = try #require(proposed)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        if kind != "missing" {
            try Data((kind == "spoof" ? "<html>" : "%PDF-1.4").utf8).write(to: file, options: .withoutOverwriting)
        }
        #expect(opened.isEmpty)
        if kind == "failed" { transfer.observer?.failed(resume: nil) }
        transfer.observer?.finished()
        transfer.observer?.finished()
        let end = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        if kind == "failed" || kind == "missing" {
            #expect(item.phase == .failed)
        } else {
            #expect(item.phase == (kind == "viewer" ? .previewFailed(file) : .saved(file)))
            let fresh = URL(filePath: file.path(percentEncoded: false))
            #expect(
                try fresh.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
        }
        #expect(opened == (kind == "pdf" || kind == "viewer" ? [file] : []))
    }

    @Test func `A burst of updates is sampled and pause stops sampling`() async throws {
        var waiting: CheckedContinuation<Void, Never>?
        func waitForSample() async throws {
            let end = ContinuousClock.now + .seconds(2)
            while waiting == nil && .now < end { await Task.yield() }
            try #require(waiting != nil)
        }
        let model = DownloadsModel(
            tick: {
                await withCheckedContinuation { waiting = $0 }
            }, files: DownloadFiles(root: root)
        ) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.cancellation = Data([1])
        model.receive(transfer)
        let item = try #require(model.items.first)
        defer { waiting?.resume() }
        for index in 1...10000 { transfer.value = Double(index) / 20000 }
        try await waitForSample()
        try #require(item.progress == 0.5)
        await item.pause()
        transfer.value = 0.75
        let first = try #require(waiting)
        waiting = nil
        first.resume()
        await Task.yield()
        #expect(transfer.reads == 1)
        #expect(item.progress == 0.5)
        await item.resume()
        try await waitForSample()
        #expect(transfer.reads == 2)
        #expect(item.progress == 0.75)
        transfer.value = nil
        let second = try #require(waiting)
        waiting = nil
        second.resume()
        try await waitForSample()
        #expect(transfer.reads == 3)
        #expect(item.progress == nil)
        await item.pause()
    }

    @Test func `A failed quarantine check removes only the failed file`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DownloadFiles(root: root)
        let model = DownloadsModel(files: FakeDownloadStorage(disk: disk)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "test.pdf", mime: "application/pdf")
        let file = try #require(destination)
        let sibling = file.deletingLastPathComponent().appending(path: "other")
        try Data("%PDF-1.4".utf8).write(to: file)
        try Data([1]).write(to: sibling)
        item.finished()
        let end = ContinuousClock.now + .seconds(3)
        while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.phase == .failed)
        #expect(!item.cleanupFailed)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(try Data(contentsOf: sibling) == Data([1]))
    }

    @Test func `A symbolic link cannot stand in for a saved PDF`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = DownloadFiles(root: root)
        let file = try await files.prepare("notes.pdf", mime: "application/pdf")
        let target = root.appending(path: "original")
        try Data("%PDF-1.4".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        await #expect(throws: CocoaError.self) { try await files.seal(file) }
    }

    @Test func `Refusing a fresh retry preserves the original resume destination`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.cancellation = Data([1])
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        try Data([1]).write(to: file)
        await item.pause()
        transfer.available = false
        await item.retry()
        #expect(item.phase == .failed)
        try #require(item.canResume)
        transfer.available = true
        await item.resume()
        try #require(item.phase == .running)
        try Data([1, 2]).write(to: file)
        transfer.observer?.finished()
        let end = ContinuousClock.now + .seconds(3)
        while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(item.phase == .saved(file))
        let fresh = URL(filePath: file.path(percentEncoded: false))
        #expect(try fresh.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
    }
}
