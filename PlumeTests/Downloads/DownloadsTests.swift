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
            try expectDownloadMark(on: file)
        }
        await model.end()
        #expect(model.items.isEmpty && model.previous.isEmpty)
        #expect(model.archive == nil)
        #expect(FileManager.default.fileExists(atPath: file.path()) == finish)
    }

    @Test(arguments: ["tool.command", "receipt.pdf.app", "run.PY", "setup.pkg", "shell.sh.txt"])
    func `A risky proposed name keeps its caution flag and its own extension`(name: String) {
        #expect(DownloadPolicy.caution(name, mime: "text/plain"))
        let saved = DownloadPolicy.name(name, mime: "text/plain")
        #expect(saved.lowercased() == name.lowercased())
        #expect(DownloadPolicy.valid(saved))
    }

    /// Text that a cleaned name drops must not hide what the file is.
    @Test(arguments: [
        "payload.command ", "payload.co\u{200B}mmand", "invoice.app .pdf", "setup.terminal", "link.inetloc",
        "profile.mobileconfig", "disk.iso", "page.svg", "library.dylib", "suite.mpkg",
    ])
    func `A disguised or active format needs caution`(name: String) {
        for mime in ["text/plain", "application/pdf"] { #expect(DownloadPolicy.caution(name, mime: mime)) }
        #expect(!DownloadPolicy.caution("notes.txt", mime: "text/plain"))
        #expect(!DownloadPolicy.caution("St. Example report.pdf", mime: "application/pdf"))
    }

    /// Trust in a site never covers what can run, or what hides its kind.
    @Test(
        arguments: [
            ("notes.csv", "text/csv", false), ("photo.jpg", nil, false),
            ("St. Example report.pdf", "application/pdf", false),
            ("archive.tar.gz", "application/gzip", false), ("notes.txt", "text/plain; charset=utf-8", false),
            ("Tool.dmg", nil, true), ("setup.PKG", "text/plain", true), ("run.command", "text/plain", true),
            ("receipt.pdf.app", "application/pdf", true), ("invoice.app .pdf", "application/pdf", true),
            ("shell.sh.txt", "text/plain", true), ("payload.co\u{200B}mmand", "text/plain", true),
            ("notes", "application/octet-stream", true), ("", nil, true), (nil, "text/csv", true),
            ("notes.txt", "application/x-apple-diskimage", true), ("notes.txt", "text/x-shellscript", true),
            ("notes.txt", " Application/X-MSDownload ; name=a", true),
            (String(repeating: "a", count: 300) + ".csv", "text/csv", true),
        ] as [(String?, String?, Bool)])
    func `A file that could run always needs a question`(name: String?, mime: String?, asks: Bool) {
        #expect(DownloadPolicy.needsQuestion(name, mime: mime) == asks)
    }

    @Test(arguments: [
        ("setup.pkg", true), ("Tool.DMG", true), ("run.command", true), ("link.webloc", true), ("notes.txt", false),
        ("photos.zip", false), ("report.pdf", false), ("app", false), ("page.html", false),
    ])
    func `Only files that can run code are called out`(name: String, runs: Bool) {
        #expect(DownloadPolicy.runsCode(name) == runs)
    }

    /// Scripts, installers and Mac, Windows and Linux programs, for both byte orders.
    @Test(arguments: [
        "23212f62", "4d5a", "78617221", "46617364", "cffaedfe", "feedfacf", "cefaedfe", "feedface", "cafebabe",
        "bebafeca", "cafebabf", "7f454c46",
    ])
    func `Programs are recognized by how they start`(start: String) throws {
        let number = try #require(UInt32(start, radix: 16))
        let bytes = withUnsafeBytes(of: number.bigEndian) { unsafe Data($0) }
        #expect(DownloadPolicy.program(bytes.suffix(start.count / 2)))
    }

    @Test(arguments: ["%PDF", "PK", "#", "", "GIF8"])
    func `Documents aren’t mistaken for programs`(start: String) {
        #expect(!DownloadPolicy.program(Data(start.utf8)))
    }

    /// The name alone can’t tell, so the receipt remembers, and older receipts still open.
    @Test func `A saved file that starts like a program stays called out`() throws {
        let file = DownloadPolicy.directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: "notes", directoryHint: .notDirectory)
        let receipt = try #require(DownloadReceipt(url: file, site: "birds.example", caution: true, program: true))
        let data = try JSONEncoder().encode(receipt)
        #expect(try JSONDecoder().decode(DownloadReceipt.self, from: data).runsCode)
        var fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["program"] = nil
        let earlier = try JSONSerialization.data(withJSONObject: fields)
        #expect(try !JSONDecoder().decode(DownloadReceipt.self, from: earlier).runsCode)
    }

    /// Finder and Spotlight would show the address that Chromium can add to a file.
    @Test(arguments: [true, false])
    func `A private download forgets its web address`(privateWindow: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(privateWindow: privateWindow, files: DownloadFiles(root: root))
        model.receive(try transport())
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        try Data("#!/bin/sh".utf8).write(to: file)
        let path = file.path(percentEncoded: false)
        let name = "com.apple.metadata:kMDItemWhereFroms"
        try #require(unsafe setxattr(path, name, "x", 1, 0, 0) == 0)
        item.finished()
        for _ in 0..<300 where item.phase == .checking { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.phase == .saved(file))
        #expect(unsafe getxattr(path, name, nil, 0, 0, 0) == (privateWindow ? -1 : 1))
        #expect(item.caution)
        await model.end()
    }

    @Test func `A failed transfer that can’t continue leaves no partial file`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root))
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        try Data([1]).write(to: file)
        transfer.observer?.failed(resume: nil)
        #expect(item.phase == .failed)
        for _ in 0..<300 where !item.canRemove { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.canRemove && !item.cleanupFailed && item.supportsRestart)
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path(percentEncoded: false)))
    }

    @Test func `An agreed replacement swaps in the new file with its mark`() async throws {
        let folder = root.appending(path: "Chosen", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "notes.txt")
        try Data("old".utf8).write(to: old)
        let files = DownloadFiles(root: root)
        let staged = try await files.prepare("notes.txt", mime: "text/plain")
        try Data("new".utf8).write(to: staged)
        _ = try await files.seal(staged)
        await #expect(throws: CocoaError.self) { try await DownloadLocation.place(staged, at: old, replacing: false) }
        #expect(try Data(contentsOf: old) == Data("old".utf8))
        _ = try await DownloadLocation.place(staged, at: old, replacing: true)
        #expect(try Data(contentsOf: old) == Data("new".utf8))
        try expectDownloadMark(on: old)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 1)
        let left = staged.deletingLastPathComponent().path(percentEncoded: false)
        #expect(!FileManager.default.fileExists(atPath: left))
    }

    @Test(
        arguments: [
            ("Plume-main.zip", "application/zip", "Plume-main.zip"),
            ("Plume-main", "application/zip", "Plume-main.zip"),
            ("Field Notes (final).tar.gz", "application/gzip", "Field Notes (final).tar.gz"),
            ("Résumé.PDF", "application/pdf", "Résumé.pdf"),
            ("", "application/pdf", "Download.pdf"),
            ("notes", "application/octet-stream", "notes"),
            ("photo.jpg", nil, "photo.jpg"),
        ] as [(String, String?, String)])
    func `A download keeps its readable name and real extension`(suggestion: String, mime: String?, expected: String) {
        #expect(DownloadPolicy.name(suggestion, mime: mime) == expected)
    }

    @Test func `A start is told once and only while it is new`() async throws {
        var now = ContinuousClock.now
        let model = DownloadsModel(now: { now })
        model.receive(try transport())
        model.receive(try transport())
        #expect(model.takeNews().map(\.ended) == [false, false])
        #expect(model.takeNews().isEmpty)
        model.receive(try transport())
        now += .milliseconds(1600)
        #expect(model.takeNews().isEmpty)
        #expect(model.items.count == 3)
        await model.end()
    }

    /// The person may be in another app when a download fails.
    @Test func `An end waits and replaces the start of the same file`() async throws {
        var now = ContinuousClock.now
        let model = DownloadsModel(now: { now })
        let transfer = try transport()
        model.receive(transfer)
        transfer.observer?.failed(resume: nil)
        now += .seconds(600)
        let news = model.takeNews()
        #expect(news.count == 1)
        #expect(news.first?.ended == true && news.first?.item === model.items.first)
        #expect(model.items.first?.outcome == false)
        await model.end()
        #expect(model.takeNews().isEmpty)
    }

    @Test func `A download stopped by hand or by quitting is no news`() async throws {
        let model = DownloadsModel()
        model.receive(try transport())
        let item = try #require(model.items.first)
        _ = model.takeNews()
        await item.cancel()
        #expect(item.phase == .cancelled && item.outcome == nil)
        #expect(model.takeNews().isEmpty)
        model.receive(try transport())
        _ = model.takeNews()
        await model.end()
        #expect(model.takeNews().isEmpty)
    }

    @Test func `Only one window consumes a notice and quit stops three transfers`() async throws {
        let model = DownloadsModel()
        for _ in 0..<3 {
            let source = try transport()
            source.cancellation = Data([1])
            model.receive(source)
        }
        #expect(model.takeNews().count == 3)
        #expect(model.takeNews().isEmpty)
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
        let folder = DownloadPolicy.directory.appending(path: id, directoryHint: .isDirectory)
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
    func `A suggested name cannot choose its path or hide itself`(suggestion: String) {
        let name = DownloadPolicy.name(suggestion, mime: "application/octet-stream")
        #expect(DownloadPolicy.valid(name))
        #expect(!name.contains("/") && !name.contains(":") && !name.contains("\\"))
        #expect(name.utf8.count <= 216)
        #expect(!name.hasPrefix(".") && !name.hasPrefix(" ") && !name.hasSuffix("."))
        #expect(!name.unicodeScalars.contains { $0.properties.generalCategory == .format || $0.value == 0 })
        #expect(URL(filePath: "/tmp/plume").appending(path: name).deletingLastPathComponent().path() == "/tmp/plume/")
    }

    @Test(arguments: ["", ".hidden", "a/b", "a:b", "a\\b", "\u{202e}gpj.exe", "..", "name.", " lead"])
    func `A stored or chosen name is rejected when unsafe`(name: String) {
        #expect(!DownloadPolicy.valid(name))
    }

    /// A finished file in staging, beside an older one that a person agreed to replace.
    private func replacement() async throws -> (staged: URL, old: URL, files: DownloadFiles) {
        let folder = root.appending(path: "Chosen", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appending(path: "notes.txt")
        try Data("old".utf8).write(to: old)
        let files = DownloadFiles(root: root.appending(path: "Staging", directoryHint: .isDirectory))
        let staged = try await files.prepare("notes.txt", mime: "text/plain")
        try Data("new".utf8).write(to: staged)
        _ = try await files.seal(staged)
        return (staged, old, files)
    }

    private func wait(until done: () async -> Bool) async throws {
        for _ in 0..<300 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test(arguments: [true, false])
    func `A replacement works on every kind of volume`(canSwap: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (staged, old, files) = try await replacement()
        let steps = DownloadLocation.Steps(canSwap: canSwap, storage: files)
        _ = try await DownloadLocation.place(staged, at: old, replacing: true, steps: steps)
        #expect(try Data(contentsOf: old) == Data("new".utf8))
        try expectDownloadMark(on: old)
        #expect(!FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)))
    }

    @Test(arguments: [true, false])
    func `A replacement that fails its last check brings the earlier file back`(canSwap: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (staged, old, files) = try await replacement()
        let before = try DownloadIdentity(old)
        var steps = DownloadLocation.Steps(canSwap: canSwap, storage: files)
        steps.mark = { if $0 == old { throw CocoaError(.fileWriteUnknown) } }
        await #expect(throws: CocoaError.self) {
            try await DownloadLocation.place(staged, at: old, replacing: true, steps: steps)
        }
        #expect(try Data(contentsOf: old) == Data("old".utf8))
        #expect(try DownloadIdentity(old) == before)
        #expect(try Data(contentsOf: staged) == Data("new".utf8))
    }

    @Test(arguments: [true, false])
    func `An earlier file that can’t go back is kept and named`(canSwap: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (staged, old, files) = try await replacement()
        var steps = DownloadLocation.Steps(canSwap: canSwap, storage: files)
        steps.mark = {
            guard $0 == old else { return }
            // Something else writes there at the worst moment.
            try FileManager.default.removeItem(at: old)
            try Data("stranger".utf8).write(to: old)
            throw CocoaError(.fileWriteUnknown)
        }
        let failure = await #expect(throws: DownloadLocation.Displaced.self) {
            try await DownloadLocation.place(staged, at: old, replacing: true, steps: steps)
        }
        let original = try #require(failure?.original)
        #expect(original.lastPathComponent == "notes.txt")
        #expect(try Data(contentsOf: original) == Data("old".utf8))
        #expect(try Data(contentsOf: old) == Data("stranger".utf8))
        #expect(try Data(contentsOf: staged) == Data("new".utf8))
    }

    @Test func `A new file that fails its last check leaves nothing behind`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let (staged, old, files) = try await replacement()
        let fresh = old.deletingLastPathComponent().appending(path: "fresh.txt")
        var steps = DownloadLocation.Steps(storage: files)
        steps.mark = { if $0 == fresh { throw CocoaError(.fileWriteUnknown) } }
        await #expect(throws: CocoaError.self) {
            try await DownloadLocation.place(staged, at: fresh, replacing: false, steps: steps)
        }
        #expect(!FileManager.default.fileExists(atPath: fresh.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)))
    }

    @Test(arguments: [2, 3])
    func `A retry that succeeds still answers for what the first attempt left`(failures: Int) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = FakeDownloadStorage(disk: DownloadFiles(root: root), allowedSeals: 1, failedDiscards: failures)
        let model = DownloadsModel(files: storage)
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let first = await item.destination(name: "notes.txt", mime: "text/plain")
        let old = try #require(first)
        try Data([1]).write(to: old)
        transfer.observer?.failed(resume: nil)
        try await wait { item.cleanupFailed }
        #expect(item.cleanupFailed && !item.canRemove)
        // The second removal belongs to the retry and the third to the saved file.
        await item.retry()
        let second = await item.destination(name: "notes.txt", mime: "text/plain")
        let new = try #require(second)
        try Data([2]).write(to: new)
        transfer.observer?.finished()
        try await wait { await storage.discards == 3 }
        try await wait { item.outcome == true && item.canCleanUp == (failures == 3) }
        #expect(item.canCleanUp == (failures == 3) && item.canRemove == (failures == 2))
        await item.cleanUp()
        #expect(!item.cleanupFailed && item.canRemove && item.outcome == true)
        #expect(!FileManager.default.fileExists(atPath: old.path(percentEncoded: false)))
        #expect(try Data(contentsOf: new) == Data([2]))
    }

    @Test func `Closing a private window removes a partial file even when its writer never stopped`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = PrivateDownloadFiles(kept: DownloadFiles(root: root))
        let model = DownloadsModel(privateWindow: true, files: storage)
        let transfer = try transport()
        transfer.cancelled = false
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes.txt", mime: "text/plain")
        let file = try #require(destination)
        try Data([1]).write(to: file)
        let folder = try #require(await storage.folder)
        #expect(DownloadPolicy.isStaging(folder) && !DownloadPolicy.isStaging(folder.deletingLastPathComponent()))
        // Another launch must not take the folder of a window that is still open.
        SessionDirectory.reclaimAbandoned()
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        await model.end()
        #expect(model.items.isEmpty)
        try await wait { !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) }
        #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
        await #expect(throws: CocoaError.self) { try await storage.prepare("late.txt", mime: "text/plain") }
    }

    @Test func `A private file that Plume keeps outlives its window`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = PrivateDownloadFiles(kept: DownloadFiles(root: root))
        let model = DownloadsModel(privateWindow: true, files: storage)
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes.txt", mime: "text/plain")
        try Data([1]).write(to: try #require(destination))
        transfer.observer?.finished()
        try await wait { item.outcome != nil }
        guard case .saved(let file) = item.phase else {
            Issue.record("Not saved")
            return
        }
        await model.end()
        #expect(file.path().hasPrefix(root.path()))
        #expect(try Data(contentsOf: file) == Data([1]))
    }

    @Test func `A verified file reaches the chosen folder with a free name and keeps its quarantine`() async throws {
        let folder = root.appending(path: "Chosen", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("taken".utf8).write(to: folder.appending(path: "Plume-main.zip"))
        let files = DownloadFiles(root: root)
        let staged = try await files.prepare("Plume-main.zip", mime: "application/zip")
        try Data("PK".utf8).write(to: staged, options: .withoutOverwriting)
        _ = try await files.seal(staged)
        let delivered = try await DownloadLocation.place(staged, in: folder)
        #expect(delivered.lastPathComponent == "Plume-main 2.zip")
        #expect(try Data(contentsOf: folder.appending(path: "Plume-main.zip")) == Data("taken".utf8))
        #expect(try delivered.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
        try expectDownloadMark(on: delivered)
        #expect(!FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path(percentEncoded: false)))
        let id = try #require(UUID(uuidString: staged.deletingLastPathComponent().lastPathComponent))
        #if os(macOS)
            let receipt = try #require(
                DownloadReceipt(id: id, delivered: delivered, site: "birds.example", caution: true))
            #expect(try await receipt.verified().standardizedFileURL == delivered.standardizedFileURL)
            let decoded = try JSONDecoder().decode(DownloadReceipt.self, from: JSONEncoder().encode(receipt))
            #expect(decoded.matches(receipt) && decoded.destination != nil)
        #else
            // Only Plume’s own folder in Files counts as delivered.
            #expect(DownloadReceipt(id: id, delivered: delivered, site: "birds.example", caution: true) == nil)
        #endif
    }

    @Test func `Delivery never replaces a link or follows it`() async throws {
        let folder = root.appending(path: "Chosen", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let elsewhere = root.appending(path: "elsewhere.txt")
        try Data("keep".utf8).write(to: elsewhere)
        let link = folder.appending(path: "notes.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: elsewhere)
        let files = DownloadFiles(root: root)
        let staged = try await files.prepare("notes.txt", mime: "text/plain")
        try Data("new".utf8).write(to: staged, options: .withoutOverwriting)
        _ = try await files.seal(staged)
        await #expect(throws: (any Error).self) {
            try await DownloadLocation.place(staged, at: link, replacing: true)
        }
        #expect(try Data(contentsOf: elsewhere) == Data("keep".utf8))
        #expect(FileManager.default.fileExists(atPath: staged.path(percentEncoded: false)))
    }

    @Test func `A receipt saved before folder delivery still decodes`() throws {
        let id = UUID()
        let legacy = Data(
            #"{"id":"\#(id.uuidString)","name":"FieldNotes.download","site":"trail.example","caution":true}"#.utf8)
        let receipt = try JSONDecoder().decode(DownloadReceipt.self, from: legacy)
        #expect(receipt.folder == nil)
        #expect(receipt.destination?.deletingLastPathComponent().lastPathComponent == id.uuidString)
    }

    @Test(arguments: ["relative/folder", "/a/../b", "/a/./b", ""])
    func `A receipt rejects a malformed delivery folder`(folder: String) throws {
        let json =
            #"{"id":"\#(UUID().uuidString)","name":"a.zip","folder":"\#(folder)","site":"trail.example","caution":true}"#
        let receipt = try JSONDecoder().decode(DownloadReceipt.self, from: Data(json.utf8))
        #expect(receipt.destination == nil)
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

    #if os(macOS)
        /// A chosen folder on a disk that is away once showed up as Downloads.
        @Test func `A chosen folder keeps its name while it can’t be reached`() async throws {
            let folder = URL.temporaryDirectory.appending(path: "Field notes " + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try folder.bookmarkData(options: [.withSecurityScope]), forKey: "downloads.folderBookmark")
            try FileManager.default.removeItem(at: folder)
            let location = DownloadLocation(defaults: defaults)
            #expect(location.custom && location.folderName == folder.lastPathComponent)
            #expect(await location.reach() == nil)
            #expect(location.custom && location.folderName == folder.lastPathComponent)
            location.useDownloads()
            #expect(await location.reach() == DownloadLocation.systemDownloads)
        }

        @Test(arguments: ["pdf", "spoof", "other", "failed", "missing", "viewer", "default"])
        func `Quarantine precedes a possible PDF open`(kind: String) async throws {
            defer { try? FileManager.default.removeItem(at: root) }
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: folder) }
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(try folder.bookmarkData(options: [.withSecurityScope]), forKey: "downloads.folderBookmark")
            let location = DownloadLocation(defaults: defaults)
            let reached = await location.reach()
            try #require(location.custom && reached?.standardizedFileURL == folder.standardizedFileURL)
            try #require(!location.opensPDFs)
            if kind != "default" { location.opensPDFs = true }
            var opened: [URL] = []
            let model = DownloadsModel(
                files: DownloadFiles(root: root),
                open: { file in
                    try expectDownloadMark(on: file)
                    opened.append(file)
                    if kind == "viewer" { throw CocoaError(.fileReadUnknown) }
                }, location: location)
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
            let delivered = folder.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
            if kind == "failed" || kind == "missing" {
                #expect(item.phase == .failed)
            } else {
                #expect(item.phase == (kind == "viewer" ? .previewFailed(delivered) : .saved(delivered)))
                let fresh = URL(filePath: delivered.path(percentEncoded: false))
                try expectDownloadMark(on: fresh)
            }
            #expect(opened == (kind == "pdf" || kind == "viewer" ? [delivered] : []))
        }
    #endif

    @Test(arguments: [true, false])
    func `Explicitly downloaded flagged files stay quarantined and never launch`(privateWindow: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(privateWindow: privateWindow, files: DownloadFiles(root: root)) { _ in
            Issue.record("A flagged file opened automatically")
        }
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
        #expect(item.phase == .saved(file))
        #expect(!model.unfinished)
        try expectDownloadMark(on: file)
        await model.end()
        #expect(FileManager.default.fileExists(atPath: file.path()))
    }

    @Test(arguments: ["running", "paused", "failed"])
    func `Cancel discards only the incomplete destination and retains the named list entry`(state: String) async throws
    {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.cancellation = Data([1])
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        let sibling = file.deletingLastPathComponent().appending(path: "other")
        try Data([1]).write(to: file)
        try Data([2]).write(to: sibling)
        if state == "paused" { await item.pause() }
        if state == "failed" { transfer.observer?.failed(resume: Data([1])) }
        #expect(item.canCancel)
        await item.cancel()
        #expect(item.phase == .cancelled)
        #expect(!item.canCancel && !item.canResume && !model.unfinished)
        #expect(model.items.first === item)
        #expect(item.name == file.lastPathComponent && item.canRemove)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(try Data(contentsOf: sibling) == Data([2]))
        await item.retry()
        await item.resume()
        #expect(transfer.attempts.isEmpty)
        await model.remove(item)
        #expect(model.items.isEmpty)
    }

    @Test func `Late completion cannot save a cancelled file`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        var completion: CheckedContinuation<Void, Never>?
        transfer.beforeCancel = { await withCheckedContinuation { completion = $0 } }
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes.pdf", mime: "application/pdf")
        let file = try #require(destination)
        try Data("%PDF-1.4".utf8).write(to: file)
        let cancellation = Task { await item.cancel() }
        let end = ContinuousClock.now + .seconds(3)
        while completion == nil && .now < end { await Task.yield() }
        try #require(completion != nil)
        #expect(item.phase == .cancelling)
        transfer.observer?.finished()
        transfer.observer?.failed(resume: Data([1]))
        #expect(item.phase == .cancelling)
        completion?.resume()
        await cancellation.value
        #expect(item.phase == .cancelled && item.receipt == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
    }

    @Test func `Cancel waits for confirmed transport stoppage before removing a partial file`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.cancelled = false
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        try Data([1]).write(to: file)
        await item.cancel()
        #expect(item.phase == .failed && item.cleanupFailed && item.canCancel)
        #expect(model.items.first === item)
        #expect(try Data(contentsOf: file) == Data([1]))
        transfer.cancelled = true
        await item.cancel()
        #expect(model.items.first === item && item.canRemove)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        await model.remove(item)
        #expect(model.items.isEmpty)
    }

    @Test func `Cancel retains the failure when the destination cannot safely be removed`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        model.receive(try transport())
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        let sibling = file.deletingLastPathComponent().appending(path: "other")
        try Data([1]).write(to: sibling)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: sibling)
        await item.cancel()
        #expect(item.phase == .failed && item.cleanupFailed)
        #expect(model.items.first === item)
        #expect(try Data(contentsOf: sibling) == Data([1]))
        try FileManager.default.removeItem(at: file)
        await item.cancel()
        #expect(item.phase == .cancelled && !item.cleanupFailed && item.canRemove)
        #expect(model.items.first === item)
        await model.remove(item)
        #expect(model.items.isEmpty)
    }

    @Test func `Remove and Clear finished cannot forget an incomplete writer`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root))
        let transfer = try transport()
        transfer.cancelled = false
        model.receive(transfer)
        let item = try #require(model.items.first)
        await model.remove(item)
        await model.clear()
        #expect(model.items.first === item)
        await item.cancel()
        #expect(item.phase == .failed && item.cleanupFailed && !item.canRemove)
        await model.remove(item)
        await model.clear()
        #expect(model.items.first === item && model.unfinished)
        transfer.cancelled = true
        await item.cancel()
        await model.clear()
        #expect(model.items.isEmpty)
    }

    @Test func `Download Again creates another row and refuses repeated or unavailable requests`() async throws {
        let model = DownloadsModel(files: DownloadFiles(root: root))
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        await item.cancel()
        #expect(item.canDownloadAgain)
        transfer.againSucceeds = false
        await item.downloadAgain()
        #expect(item.downloadAgainFailed && model.items.count == 1)
        transfer.againSucceeds = true
        transfer.beforeDownloadAgain = {
            #expect(!item.canDownloadAgain && !item.canRemove)
            await item.downloadAgain()
            await model.remove(item)
        }
        await item.downloadAgain()
        transfer.beforeDownloadAgain = nil
        #expect(!item.downloadAgainFailed && item.phase == .cancelled)
        #expect(model.items.count == 2 && model.items.last === item)
        #expect(model.items.first?.phase == .running)
        transfer.canDownloadAgain = false
        await item.downloadAgain()
        #expect(item.downloadAgainFailed && model.items.count == 2)
        await model.clear()
        transfer.canDownloadAgain = true
        #expect(!item.canDownloadAgain)
        await item.downloadAgain()
        #expect(model.items.count == 1 && model.items.first?.phase == .running)
        await model.end()
    }

    @Test(arguments: ["pausing", "paused", "restarting"])
    func `Native completion during pause or resume remains a quarantined completed file`(state: String) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DownloadsModel(files: DownloadFiles(root: root))
        let transfer = try transport()
        transfer.cancellation = Data([1])
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        try Data([1]).write(to: file)
        if state == "pausing" {
            transfer.beforePause = { item.finished() }
            await item.pause()
        } else {
            await item.pause()
            if state == "restarting" {
                transfer.beforeRestart = { item.finished() }
                await item.resume()
            } else {
                item.finished()
            }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while item.phase == .checking && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.phase == .saved(file) && item.canRemove)
        #expect(!item.canResume && !item.canCancel)
        await model.remove(item)
        #expect(model.items.isEmpty)
        #expect(try Data(contentsOf: file) == Data([1]))
    }

    @Test func `Terminal native failure while restarting cannot get overwritten by running`() async throws {
        let model = DownloadsModel(files: DownloadFiles(root: root))
        let transfer = try transport()
        transfer.cancellation = Data([1])
        model.receive(transfer)
        let item = try #require(model.items.first)
        await item.pause()
        transfer.beforeRestart = { item.failed(resume: nil) }
        await item.resume()
        #expect(item.phase == .failed && !item.canResume)
        #expect(item.canRemove)
        await model.remove(item)
        #expect(model.items.isEmpty)
    }

    @Test func `Archived Remove authenticates the selected receipt and leaves the file and other space`() async throws {
        let owner = UUID()
        let other = UUID()
        let store = LocalStorage(temporary: true, initialSpace: owner)
        try await store.saveSpace(SpaceDetails(id: other, name: "Second", position: 1))
        let keys = [owner, other].map { "downloads." + $0.uuidString }
        let files = DownloadFiles(root: DownloadPolicy.directory)
        let file = try await files.prepare("notes", mime: "text/plain")
        defer {
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        try Data([1]).write(to: file)
        _ = try await files.seal(file)
        let receipt = try #require(DownloadReceipt(url: file, site: "birds.example", caution: false))
        let forged = try #require(DownloadReceipt(url: file, site: "shore.example", caution: false))
        try await store.record(receipt, in: owner)
        try await store.record(receipt, in: other)
        await #expect(throws: LocalStorage.Failure.invalid) { try await store.removeReceipt(forged, in: owner) }

        let model = DownloadsModel()
        model.archive = DownloadArchive(storage: store, space: owner)
        await model.restore()
        #expect(model.previous.map(\.id) == [receipt.id])
        await model.remove(forged)
        #expect(model.previous.count == 1)
        async let restoring: Void = model.restore()
        await model.remove(receipt)
        await restoring
        #expect(model.previous.isEmpty)
        #expect(try await store.receipts(in: owner).isEmpty)
        #expect(try await store.receipts(in: other).map(\.id) == [receipt.id])
        #expect(try await receipt.verified() == file)
        #expect(try Data(contentsOf: file) == Data([1]))

        let copied = try #require(UserDefaults.standard.data(forKey: keys[1]))
        UserDefaults.standard.set(copied, forKey: keys[0])
        await #expect(throws: (any Error).self) { try await store.removeReceipt(receipt, in: owner) }
        await #expect(throws: (any Error).self) { try await store.clearReceipts(in: owner) }
        #expect(UserDefaults.standard.data(forKey: keys[0]) == copied)
        let unknown = UUID()
        await #expect(throws: (any Error).self) { try await store.removeReceipt(receipt, in: unknown) }
    }

    @Test func `Removing a completed live receipt forgets it on reopen without deleting its file`() async throws {
        let owner = UUID()
        let store = LocalStorage(temporary: true, initialSpace: owner)
        let key = "downloads." + owner.uuidString
        let model = DownloadsModel(files: DownloadFiles(root: DownloadPolicy.directory))
        model.archive = DownloadArchive(storage: store, space: owner)
        let transfer = try transport()
        model.receive(transfer)
        let item = try #require(model.items.first)
        let destination = await item.destination(name: "notes", mime: "text/plain")
        let file = try #require(destination)
        defer {
            UserDefaults.standard.removeObject(forKey: key)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        try Data([1]).write(to: file)
        item.finished()
        let deadline = ContinuousClock.now + .seconds(3)
        while item.phase == .checking && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(item.phase == .saved(file))
        let receipt = try #require(item.receipt)
        #expect(try await store.receipts(in: owner).map(\.id) == [receipt.id])
        await model.remove(item)
        #expect(model.items.isEmpty)
        let reopened = DownloadsModel()
        reopened.archive = DownloadArchive(storage: store, space: owner)
        await reopened.restore()
        #expect(reopened.previous.isEmpty && !reopened.hasEntries)
        #expect(try await receipt.verified() == file)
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

    @Test func `Speed uses the received byte count even with an unknown total and resets on resume`() async throws {
        var waiting: CheckedContinuation<Void, Never>?
        var now = ContinuousClock.now
        func nextSample() async throws {
            let current = try #require(waiting)
            waiting = nil
            current.resume()
            let end = ContinuousClock.now + .seconds(2)
            while waiting == nil && .now < end { await Task.yield() }
            try #require(waiting != nil)
        }
        let model = DownloadsModel(
            tick: { await withCheckedContinuation { waiting = $0 } }, now: { now },
            files: DownloadFiles(root: root)
        ) { _ in Issue.record("Unexpected open") }
        let transfer = try transport()
        transfer.cancellation = Data([1])
        transfer.bytes = 100
        transfer.supportsPause = false
        model.receive(transfer)
        let item = try #require(model.items.first)
        defer { waiting?.resume() }
        let end = ContinuousClock.now + .seconds(2)
        while waiting == nil && .now < end { await Task.yield() }
        #expect(item.bytesPerSecond == nil)
        #expect(!item.supportsPause)
        transfer.supportsPause = true
        try await nextSample()
        #expect(item.supportsPause && item.progress == nil && item.bytesPerSecond == nil)
        transfer.bytes = 600
        now = now.advanced(by: .seconds(1))
        try await nextSample()
        #expect(item.progress == nil && item.bytesPerSecond == 500)
        transfer.bytes = 50
        now = now.advanced(by: .seconds(1))
        try await nextSample()
        #expect(item.bytesPerSecond == nil)
        await item.pause()
        let pending = try #require(waiting)
        waiting = nil
        pending.resume()
        await item.resume()
        #expect(item.bytesPerSecond == nil)
        let restart = ContinuousClock.now + .seconds(2)
        while waiting == nil && .now < restart { await Task.yield() }
        transfer.bytes = 100
        now = now.advanced(by: .seconds(1))
        try await nextSample()
        #expect(item.bytesPerSecond == 50)
        await item.pause()
        #expect(item.bytesPerSecond == nil)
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

    @Test func `A flagged file that cannot be quarantined is discarded immediately`() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = DownloadFiles(root: root)
        let model = DownloadsModel(files: FakeDownloadStorage(disk: disk)) { _ in
            Issue.record("Unexpected open")
        }
        model.receive(try transport())
        let item = try #require(model.items.first)
        let proposed = await item.destination(name: "suspect.pdf.app", mime: "application/pdf")
        let file = try #require(proposed)
        let sibling = file.deletingLastPathComponent().appending(path: "other")
        try Data("%PDF-1.4".utf8).write(to: file)
        try Data([1]).write(to: sibling)
        item.finished()
        let deadline = ContinuousClock.now + .seconds(4)
        while item.phase == .checking && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.phase == .failed)
        #expect(item.receipt == nil)
        #expect(!item.cleanupFailed)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(try Data(contentsOf: sibling) == Data([1]))
    }

    @Test func `A crowded popover keeps its five most recent downloads`() async throws {
        let model = DownloadsModel(files: DownloadFiles(root: root)) { _ in Issue.record("Unexpected open") }
        for _ in 0..<7 { model.receive(try transport()) }
        #expect(model.recentItems.count == 5)
        #expect(model.recentItems.map(\.id) == model.items.prefix(5).map(\.id))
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

    /// A folder swapped for a link must not lead the cleanup to someone else’s file.
    @Test(arguments: [false, true])
    func `Cleanup never follows a linked folder and leaves no empty one`(linked: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let files = DownloadFiles(root: root)
        let file = try await files.prepare("notes.txt", mime: "text/plain")
        let folder = file.deletingLastPathComponent()
        let outside = root.appending(path: "outside", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        let other = outside.appending(path: "notes.txt")
        try Data("keep".utf8).write(to: other)
        if linked {
            let path = folder.path(percentEncoded: false)
            try FileManager.default.removeItem(atPath: path)
            try FileManager.default.createSymbolicLink(
                atPath: String(path.dropLast()), withDestinationPath: outside.path(percentEncoded: false))
            await #expect(throws: CocoaError.self) { try await files.discard(file) }
        } else {
            try Data("part".utf8).write(to: file)
            try await files.discard(file)
            #expect(!FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
            // A second cleanup finds nothing left to do.
            try await files.discard(file)
        }
        #expect(try Data(contentsOf: other) == Data("keep".utf8))
    }

    /// Cutting a long name must not leave a dot at its end, which Plume itself refuses later.
    @Test func `A long name stays valid after it is cut`() {
        let name = DownloadPolicy.name(String(repeating: "a", count: 199) + ".not_valid_ext_1234567", mime: nil)
        #expect(DownloadPolicy.valid(name))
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
        try expectDownloadMark(on: fresh)
    }
}
