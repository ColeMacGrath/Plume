import Foundation
import Testing

@testable import Plume

/// Checks what Plume asks the Chrome Web Store and how it reads the answers, without a network.
struct ChromeStoreTests {
    private let id = String(repeating: "abcdefgh", count: 4)
    private let other = String(repeating: "ponmlkji", count: 4)

    @Test(arguments: [
        ("https://chromewebstore.google.com/detail/garden/ID", true),
        ("https://chromewebstore.google.com/detail/ID?hl=es", true),
        ("https://chromewebstore.google.com/detail/garden/ID/reviews", true),
        ("https://chrome.google.com/webstore/detail/garden/ID", true),
        ("https://chromewebstore.google.com/category/extensions/ID", false),
        ("https://chromewebstore.google.com/detail/garden/abcd", false),
        ("https://chromewebstore.google.com.example.com/detail/garden/ID", false),
        ("https://chrome.google.com/detail/garden/ID", false),
        ("http://chromewebstore.google.com/detail/garden/ID", false),
        ("https://USERchromewebstore.google.com/detail/garden/ID", false),
        ("https://chromewebstore.google.com:8443/detail/garden/ID", false),
    ])
    func `Only store pages name an extension`(address: String, found: Bool) throws {
        let url = try #require(URL(string: address.replacing("ID", with: id).replacing("USER", with: "fern" + "@")))
        #expect(ChromeStore.identifier(on: url) == (found ? id : nil))
    }

    @Test func `Requests name only extensions and the Chromium version`() throws {
        let url = try #require(ChromeStore.address([(id, "1.2")], chromium: "156.0.1.2", checking: true))
        #expect(
            url.absoluteString
                == "https://clients2.google.com/service/update2/crx?response=updatecheck&os=mac&arch=arm64"
                + "&prod=chromiumcrx&prodversion=156.0.1.2&acceptformat=crx3&x=id%3D\(id)%26v%3D1.2%26uc")
        #expect(ChromeStore.address([("../\(id)", nil)], chromium: "156.0.1.2", checking: false) == nil)
        #expect(ChromeStore.address([], chromium: "156.0.1.2", checking: false) == nil)
    }

    private func read(_ apps: String, for ids: [String]? = nil) -> [String: ChromeUpdates.Verdict] {
        ChromeUpdates.read(Data("<?xml version='1.0'?><gupdate>\(apps)</gupdate>".utf8), for: ids ?? [id, other])
    }

    @Test func `Only higher versions count as updates`() {
        for (version, newer) in [("1.10", true), ("1.9", false), ("1.8", false)] {
            #expect(ChromeStore.isVersion(version, newerThan: "1.9") == newer)
        }
    }

    /// The words of the real store, and answers that only look like them.
    @Test(arguments: [
        (#"<app appid="ID"><updatecheck status="ok" version="1.10"/></app>"#, ChromeUpdates.Verdict.offered("1.10")),
        ("<app appid='ID' status = 'ok'><updatecheck version='2' status='ok'/></app>", .offered("2")),
        (#"<app appid="ID" status="ok"><updatecheck status="noupdate"/></app>"#, .current),
        (#"<app appid="ID" status="error-unknownApplication"/>"#, .withdrawn(.removed)),
        (#"<app appid="ID"><updatecheck _malware="true" status="noupdate"/></app>"#, .withdrawn(.harmful)),
        (#"<app appid="ID"><updatecheck _malware='true' status="ok" version="2"/></app>"#, .withdrawn(.harmful)),
        (#"<app appid="ID"><updatecheck _policy_violation="true" status="noupdate"/></app>"#, .withdrawn(.removed)),
        (#"<app appid="ID"><updatecheck _malware="false" status="noupdate"/></app>"#, .current),
        (#"<app appid="ID"><updatecheck status="ok"/></app>"#, .failed),
        (#"<app appid="ID"><updatecheck status="ok" version="1.1&quot;"/></app>"#, .failed),
        (#"<app appid="ID"><updatecheck status="error-internal"/></app>"#, .failed),
        (#"<app appid="ID" status="error-internal"><updatecheck status="noupdate"/></app>"#, .failed),
        (#"<app appid="ID"/>"#, .failed),
        (#"<app appid="ID"><updatecheck status="noupdate"/><updatecheck status="ok" version="3"/></app>"#, .failed),
        (#"<app appid="ID"><event><updatecheck status="noupdate"/></event></app>"#, .failed),
        (
            #"<app appid="ID"><updatecheck status="noupdate"/></app><app appid="ID"><updatecheck status="ok" version="3"/></app>"#,
            .failed
        ),
    ])
    func `The store’s answer has one meaning`(answer: String, verdict: ChromeUpdates.Verdict) {
        #expect(read(answer.replacing("ID", with: id)) == [id: verdict])
    }

    @Test func `One extension never inherits another’s answer`() {
        let clean = #"<app appid="\#(other)"><updatecheck status="noupdate"/></app>"#
        #expect(read(#"<app appid="\#(id)" status="error-x"/>"# + clean) == [id: .failed, other: .current])
        #expect(read(clean) == [other: .current])
        #expect(read(clean, for: [id]).isEmpty)
    }

    @Test func `A damaged answer says nothing`() {
        let good = #"<app appid="\#(id)"><updatecheck status="noupdate"/></app>"#
        #expect(ChromeUpdates.read(Data("<gupdate>\(good)</gupdate>".utf8), for: [id]) == [id: .current])
        #expect(ChromeUpdates.read(Data(), for: [id]).isEmpty)
        #expect(ChromeUpdates.read(Data(good.utf8), for: [id]).isEmpty)
        #expect(ChromeUpdates.read(Data("<gupdate>\(good)".utf8), for: [id]).isEmpty)
        #expect(ChromeUpdates.read(Data(count: ChromeUpdates.limit + 1), for: [id]).isEmpty)
        #expect(ChromeUpdates.read("<gupdate>\(good)</gupdate>".data(using: .utf16) ?? Data(), for: [id]).isEmpty)
        for entity in ["\"noupdate\"", "SYSTEM \"file:///etc/hosts\""] {
            let text = "<!DOCTYPE gupdate [<!ENTITY a \(entity)>]><gupdate>\(good)</gupdate>"
            #expect(ChromeUpdates.read(Data(text.utf8), for: [id]).isEmpty)
        }
    }

    @Test(arguments: [
        ("<all_urls>", "https://a.example/x", true), ("*://*/*", "https://a.example/x", true),
        ("https://*.example.com/*", "https://www.example.com/", true),
        ("https://*.example.com/*", "https://example.com/", true),
        ("https://*.example.com/*", "https://badexample.com/", false),
        ("https://example.com/a*", "https://example.com/b", false),
        ("http://example.com/*", "https://example.com/", false),
        ("<all_urls>", "chrome-extension://abc/page.html", false), ("nonsense", "https://example.com/", false),
    ])
    func `Site access follows Chrome’s patterns`(pattern: String, address: String, covers: Bool) throws {
        #expect(ChromeExtension.pattern(pattern, covers: try #require(URL(string: address))) == covers)
    }
}
