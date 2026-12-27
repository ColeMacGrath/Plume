import Testing
@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks the browser picker and the selected page's response to its completion.
@MainActor struct UploadPickerTests {
    @Test(arguments: ["same site", "other site", "back", "trust", "focus", "closed", "hidden"])
    func `Changed pages never receive a late selection and all file scopes end`(change: String) async throws {
        let page = FakePage.website().navigation
        let window = NSWindow()
        let site = try #require(page.secureSite)
        let original = page.location
        let other = try #require(AddressInput.destination("elsewhere.example"))
        let next = try #require(AddressInput.destination(site + "/next"))
        let files = ["a", "b"].map { URL.temporaryDirectory.appending(path: $0) }
        var released = [URL]()
        var cancelled = false
        page.canAnswer = { true }
        page.releaseFile = { released.append($0) }
        page.pickFiles = { [weak page] _, _, _ in
            switch change {
            case "same site": page?.location = .web(next, secure: true)
            case "other site": page?.location = .web(other, secure: true)
            case "back":
                page?.location = .web(other, secure: true)
                page?.location = original
            case "trust": page?.location = .web(next, secure: false)
            case "focus": page?.canAnswer = { false }
            case "closed": page?.reset()
            default: page?.dismissPanels()
            }
            cancelled = Task.isCancelled
            return files
        }
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == nil)
        #expect(released == files)
        #expect(cancelled == (change != "focus"))
    }

    @Test func `Only one file sheet can run and its scopes remain active through delivery`() async throws {
        let page = FakePage.website().navigation
        let window = NSWindow()
        let site = try #require(page.secureSite)
        let file = URL.temporaryDirectory.appending(path: "chosen")
        var calls = 0
        var rejected = 0
        var events = [String]()
        page.canAnswer = { true }
        page.releaseFile = { url in
            #expect(url == file)
            events.append("release")
        }
        page.pickFiles = { [weak page] _, _, _ in
            calls += 1
            guard calls == 1 else { return nil }
            for _ in 0..<1000 {
                page?.selectFiles(in: window, site: site, multiple: true) { if $0 == nil { rejected += 1 } }
            }
            return [file]
        }
        #expect(await page.selectFiles(in: window, site: site + ":8443", multiple: false) == nil)
        #expect(calls == 0)
        await withCheckedContinuation { reply in
            page.selectFiles(in: window, site: site, multiple: false) { files in
                #expect(files == [file])
                events.append("deliver")
                reply.resume()
            }
        }
        #expect(calls == 1)
        #expect(rejected == 1000)
        #expect(events == ["deliver", "release"])
    }

    @Test(arguments: [true, false])
    func `A popup offer or leave warning cannot share the file sheet`(popup: Bool) async throws {
        let page = FakePage.website().navigation
        let site = try #require(page.secureSite)
        let window = NSWindow()
        page.canAnswer = { true }
        var calls = 0
        page.pickFiles = { _, _, _ in
            calls += 1
            return [URL.temporaryDirectory.appending(path: "selected")]
        }
        if popup {
            page.panels.offer(from: site, url: URL(string: "https://notes.example"))
        } else {
            page.panels.ask(site: site, kind: .leave, message: "") { _ in }
        }
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == nil)
        #expect(calls == 0)
    }

    @Test func `A site question arriving during selection cancels the file reply`() async throws {
        let page = FakePage.website().navigation
        let site = try #require(page.secureSite)
        let window = NSWindow()
        page.canAnswer = { true }
        page.pickFiles = { [weak page] _, _, _ in
            page?.panels.ask(site: site, kind: .leave, message: "") { _ in }
            page?.panels.cancel()
            return [URL.temporaryDirectory.appending(path: "selected")]
        }
        #expect(await page.selectFiles(in: window, site: site, multiple: false) == nil)
    }

    @Test func `A picker result belongs to the initiating document`() async throws {
        let page = FakePage.website().navigation
        let site = try #require(page.secureSite)
        let window = NSWindow()
        page.canAnswer = { true }
        let first = URL.temporaryDirectory.appending(path: "one")
        let second = URL.temporaryDirectory.appending(path: "two")
        var result: [URL]?
        var change = false
        var calls = 0
        var released = [URL]()
        page.releaseFile = { released.append($0) }
        page.pickFiles = { [weak page] host, recipient, multiple in
            calls += 1
            #expect(host === window)
            #expect(recipient == site)
            if change { page?.dismissPanels() }
            return result
        }
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == nil)
        result = [first, second]
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == result)
        #expect(await page.selectFiles(in: window, site: site, multiple: false) == nil)
        result = [second]
        #expect(await page.selectFiles(in: window, site: site, multiple: false) == [second])
        change = true
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == nil)
        page.canAnswer = { false }
        #expect(await page.selectFiles(in: window, site: site, multiple: true) == nil)
        #expect(calls == 5)
        #expect(released == [first, second, first, second, second, second])
    }

    @Test func `Only explicitly picked regular files qualify for upload`() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let first = directory.appending(path: "one")
        let second = directory.appending(path: "two")
        let link = directory.appending(path: "symlink")
        let alias = directory.appending(path: "alias")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        try manager.createSymbolicLink(at: link, withDestinationURL: second)
        let bookmark = try second.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(bookmark, to: alias)
        let metadata = try alias.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey])
        try #require(metadata.isRegularFile == true)
        try #require(metadata.isSymbolicLink == false)
        try #require(metadata.isAliasFile == true)
        #expect(await UploadPicker.validate([first], multiple: true) == [first])
        #expect(await UploadPicker.validate([first, second], multiple: false) == nil)
        #expect(await UploadPicker.validate([first, second], multiple: true) == [first, second])
        #expect(await UploadPicker.validate([link], multiple: false) == nil)
        #expect(await UploadPicker.validate([first, link], multiple: true) == nil)
        #expect(await UploadPicker.validate([alias], multiple: false) == nil)
        #expect(await UploadPicker.validate([first, alias], multiple: true) == nil)
        #expect(await UploadPicker.validate([first, directory], multiple: true) == nil)
        #expect(await UploadPicker.validate([directory.appending(path: "missing")], multiple: false) == nil)
        #expect(await UploadPicker.validate([directory], multiple: true) == nil)
        #expect(await UploadPicker.validate([], multiple: true) == nil)
        #expect(PageNavigation().pickFiles == nil)
    }
}

extension PageNavigation {
    /// Waits for the fake picker's answer using the browser's callback path.
    ///
    /// - Parameters:
    ///   - window: The window retained by the test.
    ///   - site: The simulated HTTPS authority.
    ///   - multiple: Whether several URLs are expected.
    /// - Returns: The simulated choice, or nil for a rejected or cancelled request.
    fileprivate func selectFiles(in window: NSWindow, site: String, multiple: Bool) async -> [URL]? {
        await withCheckedContinuation { reply in
            selectFiles(in: window, site: site, multiple: multiple) { reply.resume(returning: $0) }
        }
    }
}
