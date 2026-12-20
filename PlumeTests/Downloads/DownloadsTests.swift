import Foundation
import Testing
@testable import Plume

/// Exercises simulated transfers in unique temporary folders without opening another app.
@Suite(.serialized)
@MainActor struct DownloadsTests {
    @Test func `The transfer target follows the list even after a failed transfer`() async throws {
        let model = DownloadsModel(privateWindow: true)
        #expect(!model.hasEntries)
        let transfer = try transport()
        model.receive(transfer)
        #expect(model.hasEntries)
        transfer.observer?.failed(resume: nil)
        #expect(model.hasEntries)
        await model.end()
        #expect(!model.hasEntries)
    }

    @Test(arguments: [true, false])
    func `Private transfers keep quarantined completions without receipts or Preview`(finish: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(privateWindow: true, files: DownloadFiles(root: root)) { _ in
            Issue.record("Unexpected automatic preview")
        }
        let transfer = try transport()
        model.receive(transfer)
        let target = await transfer.observer?.destination(name: "sample.pdf", mime: "application/pdf")
        let file = try #require(target)
        try Data("%PDF-1.4".utf8).write(to: file, options: .withoutOverwriting)
        if finish {
            transfer.observer?.finished()
            let deadline = ContinuousClock.now + .seconds(4)
            while model.items.first?.phase == .checking && .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(model.items.first?.phase == .saved(file))
            #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
        }
        await model.end()
        #expect(model.items.isEmpty && model.previous.isEmpty)
        #expect(model.archive == nil)
        #expect(FileManager.default.fileExists(atPath: file.path()) == finish)
    }

    @Test(arguments: ["tool.command", "receipt.pdf.app", "run.PY", "setup.pkg", "shell.sh.txt"])
    func `A risky proposed name still warns after a safe rename`(name: String) {
        #expect(DownloadFiles.caution(name, mime: "text/plain"))
        #expect(DownloadFiles.name(name, mime: "text/plain").hasSuffix(".txt"))
    }

    @Test func `Only one window consumes a flight and quit stops three transfers`() async throws {
        let model = DownloadsModel()
        for _ in 0..<3 {
            let source = try transport()
            source.cancellation = Data([1])
            model.receive(source)
        }
        let arrival = try #require(model.arrival)
        #expect(model.consume(arrival))
        #expect(!model.consume(arrival))
        #expect(model.unfinished)
        #expect(model.items.count == 3)
        await model.end()
        #expect(!model.unfinished)
        #expect(model.items.allSatisfy { !$0.canResume && $0.phase == .failed })
        model.receive(try transport())
        #expect(model.items.count == 3)
    }

    @Test func `A completed file reference cannot point outside the private download folder`() async throws {
        let id = UUID().uuidString
        let wrong = root.appending(path: id).appending(path: "untrusted.txt")
        #expect(DownloadReceipt(url: wrong, site: "birds.example", caution: true) == nil)
        let folder = DownloadFiles.directory.appending(path: id, directoryHint: .isDirectory)
        let sample = folder.appending(path: "notes.txt", directoryHint: .notDirectory)
        let receipt = try #require(DownloadReceipt(url: sample, site: "birds.example", caution: false))
        await #expect(throws: (any Error).self) { try await receipt.verified() }
        #expect(DownloadReceipt(url: sample, site: "birds.example/path", caution: false) == nil)
    }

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
            name: "../../sample.pdf", mime: kind == "other" ? "text/plain" : "application/pdf")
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

    @Test(arguments: ["keep", "discard", "remember", "private", "quit"])
    func `Flagged files stay quarantined and never launch`(choice: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(privateWindow: choice == "private", files: DownloadFiles(root: root)) { _ in
            Issue.record("A flagged file opened automatically")
        }
        model.keepFlagged = { choice == "remember" || choice == "private" }
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let proposed = await item.destination(name: "../../fake.pdf.app", mime: "application/pdf")
        let file = try #require(proposed)
        try Data("%PDF-1.4".utf8).write(to: file, options: .withoutOverwriting)
        item.finished()
        let end = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.caution)
        if choice != "remember" {
            try #require(item.phase == .review && item.receipt == nil && model.unfinished)
            if choice == "quit" {
                await model.end()
                #expect(!FileManager.default.fileExists(atPath: file.path()))
                return
            }
            item.decide(keep: choice == "keep")
            item.decide(keep: choice != "keep")
            while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        }
        if choice == "remember" || choice == "keep" {
            #expect(item.phase == .saved(file))
            #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.isEmpty == false)
        } else {
            #expect(item.phase == .discarded)
            #expect(!FileManager.default.fileExists(atPath: file.path()))
        }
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

    @Test func `A failed second quarantine check discards a reviewed file immediately`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DownloadFiles(root: root)
        let model = DownloadsModel(files: FakeDownloadStorage(disk: disk, allowedSeals: 1)) { _ in
            Issue.record("Unexpected open")
        }
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let proposed = await item.destination(name: "suspect.pdf.app", mime: "application/pdf")
        let file = try #require(proposed)
        let sibling = file.deletingLastPathComponent().appending(path: "other")
        try Data("%PDF-1.4".utf8).write(to: file)
        try Data([1]).write(to: sibling)
        item.finished()
        let firstDeadline = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < firstDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(item.phase == .review)
        item.decide(keep: true)
        let secondDeadline = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < secondDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.phase == .failed)
        #expect(item.receipt == nil)
        #expect(!item.cleanupFailed)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(try Data(contentsOf: sibling) == Data([1]))
    }

    @Test func `An older download awaiting review stays visible in a crowded popover`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        model.receive(try transport())
        let item = try #require(model.items.first)
        let proposed = await item.destination(name: "suspect.txt.command", mime: "text/plain")
        let file = try #require(proposed)
        try Data("notes".utf8).write(to: file)
        for _ in 0..<6 { model.receive(try transport()) }
        #expect(!model.recentItems.contains { $0 === item })
        item.finished()
        let end = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        try #require(item.phase == .review)
        #expect(model.recentItems.first === item)
        #expect(model.recentItems.count == 5)
        #expect(model.recentItems.dropFirst().map(\.id) == model.items.prefix(4).map(\.id))
        await model.end()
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
