import AuthenticationServices
import Foundation
import Testing
@testable import Plume

/// Checks outside link handling without registering a scheme or using a real account.
@MainActor struct ExternalLinksTests {
    @Test func receivingTab() async throws {
        let first = try #require(AddressInput.destination("birds.example/nest"))
        let link = try #require(AddressInput.destination("garden.example/field"))
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        let temporary = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown(); temporary.shutdown() }
        #expect(!ExternalLinks.openTab(link, in: tabs))
        await temporary.restore(UUID())
        #expect(!ExternalLinks.openTab(link, in: temporary))
        await tabs.restore(UUID())
        try #require(ExternalLinks.openTab(first, in: tabs))
        #expect(tabs.session.tabs.count == 1)
        tabs.current?.navigation.location = .web(first, secure: true)
        let previous = try #require(tabs.selected?.id)
        #expect(ExternalLinks.openTab(link, in: tabs))
        #expect(tabs.selected?.id != previous)
        #expect(tabs.session.tabs.first?.address == first)
        #expect(tabs.current?.navigation.recordInitialVisit == true)
        let plain = try #require(URL(string: "http://garden.example").flatMap(WebAddress.init))
        #expect(!ExternalLinks.openTab(plain, in: tabs))
        #expect(tabs.session.tabs.count == 2)
    }

    @Test func localHTMLScope() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "index.HTML")
        try "<p>Example</p>".write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(LocalHTML(url))
        #expect(await file.scope(folder: nil) == url)
        #expect(await file.scope(folder: folder) == folder)
        #expect(await file.scope(folder: folder.deletingLastPathComponent()) == nil)
        let link = folder.appending(path: "alias.html")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let alias = try #require(LocalHTML(link))
        #expect(await alias.scope(folder: nil) == nil)
        for input in [
            "file://server/share/example.html", "file:///tmp/page.html?other", "file:///tmp/file.js",
            "https://birds.example/page.html", "file:///tmp/file%00.html",
        ] {
            #expect(URL(string: input).flatMap(LocalHTML.init) == nil)
        }
    }

    @Test func `A recovering window keeps at most sixteen checked links to itself`() throws {
        let receiving = IncomingLinks()
        let other = IncomingLinks()
        let invalid = try #require(URL(string: "file:///tmp/example"))
        receiving.receive(invalid)
        #expect(receiving.pending.isEmpty)
        #expect(receiving.rejected)
        receiving.rejected = false
        let link = try #require(URL(string: "https://example.com/article"))
        for _ in 0..<16 { receiving.receive(link) }
        #expect(!receiving.rejected)
        receiving.receive(link)
        #expect(receiving.pending.count == 16)
        #expect(receiving.rejected)
        #expect(other.pending.isEmpty)
        #expect(!other.rejected)
    }

    @Test(arguments: [
        "file:///tmp/page", "javascript:alert(1)", "data:text/plain,example", "about:blank", "plume://open",
        "https://localhost:99999/", "https://127.1/",
        "http://outside.example:8080/", "https://outside.example/%00", "http://0x7f000001/",
        "https://outside.example/" + String(repeating: "x", count: 8192),
    ])
    func `Invalid links never turn into visits or web searches`(text: String) {
        let url = URL(string: text, encodingInvalidCharacters: false)
        #expect(url.flatMap(ExternalLinks.destination) == nil)
    }

    @Test func `A link carrying credentials never opens`() throws {
        var link = try #require(URLComponents(string: "https://outside.example/"))
        link.user = "user"
        link.password = UUID().uuidString
        let url = try #require(link.url)
        #expect(ExternalLinks.destination(url) == nil)
    }

    @Test func `HTTP links upgrade before handoff and keep encoded data`() throws {
        let url = try #require(URL(string: "http://outside.example:80/item%2Fnext?source=app#notes"))
        #expect(
            ExternalLinks.destination(url)?.url.absoluteString == "https://outside.example/item%2Fnext?source=app#notes"
        )
        let relative = try #require(URL(string: "/next", relativeTo: url))
        #expect(ExternalLinks.destination(relative) == nil)
    }

    @Test func `Only the matching request receives a callback`() throws {
        let destination = ASWebAuthenticationSession.Callback.https(host: "return.example", path: "/complete")
        let other = ASWebAuthenticationSession.Callback.customScheme("sample-app")
        let allowed = try #require(URL(string: "https://return.example/complete?code=sample"))
        let custom = try #require(URL(string: "sample-app://done?code=sample"))
        #expect(BrowserAuthentication.accepts(allowed, matching: destination))
        #expect(!BrowserAuthentication.accepts(allowed, matching: other))
        #expect(BrowserAuthentication.accepts(custom, matching: other))
        #expect(!BrowserAuthentication.accepts(custom, matching: destination))
        var spoof = try #require(URLComponents(string: "https://return.example/complete"))
        spoof.user = "spoof"
        let spoofed = try #require(spoof.string)
        for raw in [
            "https://return.example.evil.example/complete", "https://return.example/wrong",
            "http://return.example/complete", spoofed,
        ] {
            let url = try #require(URL(string: raw))
            #expect(!BrowserAuthentication.accepts(url, matching: destination))
        }
    }
}
