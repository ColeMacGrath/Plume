import AppKit
import Testing
@testable import Plume

/// Checks the browser picker and the selected page's response to its completion.
@MainActor struct UploadPickerTests {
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
    }

    @Test func `Only explicitly picked regular files qualify for upload`() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let first = directory.appending(path: "one")
        let second = directory.appending(path: "two")
        let link = directory.appending(path: "alias")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        try manager.createSymbolicLink(at: link, withDestinationURL: second)
        #expect(await UploadPicker.validate([first], multiple: true) == [first])
        #expect(await UploadPicker.validate([first, second], multiple: false) == nil)
        #expect(await UploadPicker.validate([first, second], multiple: true) == [first, second])
        #expect(await UploadPicker.validate([link], multiple: false) == nil)
        #expect(await UploadPicker.validate([directory], multiple: true) == nil)
        #expect(await UploadPicker.validate([], multiple: true) == nil)
        #expect(PageNavigation().pickFiles == nil)
    }
}
