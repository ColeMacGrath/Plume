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

    @Test func `Only higher versions count as updates`() {
        func answer(_ version: String) -> Data {
            Data(
                """
                <gupdate><app appid="\(other)"><updatecheck status="noupdate"/></app>
                <app appid="\(id)"><updatecheck codebase="https://a.example/" version="\(version)"/></app></gupdate>
                """.utf8)
        }
        let current = [(id: id, version: "1.9"), (id: other, version: "1.0")]
        #expect(ChromeStore.newer(answer("1.10"), than: current) == [id])
        #expect(ChromeStore.newer(answer("1.9"), than: current).isEmpty)
        #expect(ChromeStore.newer(answer("1.8"), than: current).isEmpty)
        #expect(ChromeStore.newer(answer("1.10&quot;"), than: current).isEmpty)
        #expect(ChromeStore.newer(Data(), than: current).isEmpty)
    }

    /// The words of the real store for an extension it doesn’t know, a harmful one and an ordinary one.
    @Test func `Only the store’s own words withdraw an extension`() {
        func answer(_ app: String, _ check: String) -> Data {
            let first = #"<app appid="\#(other)" status="ok"><updatecheck status="ok" version="1"/></app>"#
            return Data("<gupdate>\(first)\(app)\(check)</gupdate>".utf8)
        }
        let known = #"<app appid="\#(id)" cohort="1::" status="ok">"#
        let gone = #"<app appid="\#(id)" status="error-unknownApplication"/>"#
        #expect(
            ChromeStore.standing(answer(gone, ""), of: [id, other])
                == [id: .removed, other: nil])
        let harmful = ChromeStore.Withdrawal.harmful
        for (check, said) in [
            (#"<updatecheck _esbAllowlist="false" _malware="true" status="noupdate"/></app>"#, harmful),
            (#"<updatecheck _policy_violation="true" status="noupdate"/></app>"#, .removed),
            (#"<updatecheck status="noupdate"/></app>"#, nil),
            (#"<updatecheck _malware="false" status="ok" version="2"/></app>"#, nil),
        ] {
            #expect(ChromeStore.standing(answer(known, check), of: [id]) == [id: said])
        }
        #expect(ChromeStore.standing(answer(known, "</app>"), of: [id]).isEmpty)
        #expect(ChromeStore.standing(answer("", ""), of: [id]).isEmpty)
        #expect(ChromeStore.standing(Data(), of: [id]).isEmpty)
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
