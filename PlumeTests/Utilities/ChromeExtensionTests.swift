import Foundation
import Testing

@testable import Plume

/// Prepares small unpacked extensions written by each test.
struct ChromeExtensionTests {
    private let id = String(repeating: "abcdefgh", count: 4)
    private let key = Data("developer key".utf8)
    private let script = Data("// support".utf8)

    private func folder(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        for (path, text) in files {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        return folder
    }

    private func prepare(_ folder: URL) throws -> ChromeExtension {
        try ChromeExtension.prepare(folder, id: id, key: key, script: script, chromium: 156)
    }

    private func text(_ folder: URL, _ path: String) throws -> String {
        String(decoding: try Data(contentsOf: folder.appending(path: path)), as: UTF8.self)
    }

    @Test func `A prepared extension keeps its identifier and its own scripts`() throws {
        let worker = "console.log('fern')"
        let folder = try folder([
            "manifest.json": """
            {
              // Chromium accepts comments here.
              "manifest_version": 3, "name": "__MSG_Name__", "version": "1.2", "default_locale": "zz",
              "description": "Tide\\u202e pools", "update_url": "https://plume-fixture.invalid/update",
              "permissions": ["tabs", "storage", "chrome://favicon/"], "host_permissions": ["https://*/*", "file:///*"],
              "content_scripts": [{"matches": ["https://example.com/*", "File:///*"], "js": ["page.js"]}],
              "background": {"service_worker": "./js/worker.js", "type": "module"},
              "action": {"default_popup": "popup.html?compact=1"}, "options_page": "missing.html",
              "icons": {"16": "small.png", "128": "/large.png"},
              "content_security_policy": {"extension_pages": "default-src 'none'; script-src 'self'"}
            }
            """,
            "_locales/zz/messages.json": #"{"name": {"message": "Garden"}}"#, "js/worker.js": worker,
            "popup.html": "<!-- <head> --><html><HEAD lang=en><script src=popup.js></script>", "small.png": "1",
            "large.png": "1", "page.js": "1",
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try prepare(folder)
        #expect(result.id == id)
        #expect(result.name == "Garden")
        #expect(result.summary == "Tide pools")
        #expect(result.permissions == ["storage", "tabs"])
        #expect(result.sites == ["https://*/*", "https://example.com/*"])
        #expect(result.popup == "popup.html")
        #expect(result.options == nil)
        #expect(result.icon == "large.png")

        let manifest = try manifest(folder)
        let policy = try #require(manifest["content_security_policy"] as? [String: String])
        #expect(manifest["key"] as? String == key.base64EncodedString())
        #expect(manifest["update_url"] == nil)
        #expect(manifest["host_permissions"] as? [String] == ["https://*/*"])
        #expect((manifest["background"] as? [String: Any])?["service_worker"] as? String == "js/plume-worker.js")
        #expect(
            policy["extension_pages"]
                == "default-src 'none'; script-src 'self'; connect-src https://plume-extension.invalid")
        #expect(try text(folder, "js/worker.js") == worker)
        #expect(
            try text(folder, "js/plume-worker.js") == "import \"/plume-support.js\";\nimport \"./worker.js\";\n")
        #expect(
            try text(folder, "popup.html")
                == "<!-- <head> --><html><HEAD lang=en><script src=\"/plume-support.js\"></script>"
                + "<script src=popup.js></script>")
        // Preparing twice would hide the developer’s worker behind a second copy.
        #expect(throws: ChromeExtension.Failure.manifest) { try prepare(folder) }
    }

    @Test func `Retired, newer and unreadable extensions are refused unchanged`() throws {
        for (manifest, failure) in [
            (#"{"manifest_version": 2, "name": "Garden", "version": "1"}"#, ChromeExtension.Failure.retired),
            (
                #"{"manifest_version": 3, "name": "Garden", "version": "1", "minimum_chrome_version": "157.0"}"#,
                .newer
            ),
            (#"{"manifest_version": 3, "name": "Garden", "version": "1", "theme": {}}"#, .manifest),
            (#"{"manifest_version": 3, "name": "Garden", "version": "1", "permissions": ["proxy"]}"#, .conflict),
            (#"{"manifest_version": 3, "version": "1"}"#, .manifest),
            (#"{"manifest_version": 3, "name": "Garden", "version": "1", "moss": NaN}"#, .manifest), ("[]", .manifest),
            ("{", .manifest),
        ] {
            let folder = try folder(["manifest.json": manifest, "popup.html": "<html>"])
            defer { try? FileManager.default.removeItem(at: folder) }
            #expect(throws: failure) { try prepare(folder) }
            #expect(try text(folder, "manifest.json") == manifest)
            #expect(try text(folder, "popup.html") == "<html>")
        }
    }

    @Test func `Plume’s protection settings stay out of an extension’s reach`() throws {
        let folder = try folder([
            "manifest.json": """
            {"manifest_version": 3, "name": "Garden", "version": "1", "permissions": ["privacy", "storage"],
             "optional_permissions": ["privacy", "debugger", "tabs"]}
            """
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try prepare(folder).permissions == ["storage"])
        let manifest = try manifest(folder)
        #expect(manifest["permissions"] as? [String] == ["storage"])
        #expect(manifest["optional_permissions"] as? [String] == ["tabs"])
        #expect((manifest["plume"] as? [String: Any])?["privacy"] as? Bool == true)
    }

    @Test func `Paths can’t leave the extension`() throws {
        let folder = try folder([
            "manifest.json": """
            {"manifest_version": 3, "name": "Garden", "version": "1", "action": {"default_popup": "../popup.html"},
             "options_ui": {"page": "js"}, "background": {"service_worker": "../worker.js"}}
            """, "js/a.js": "1",
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try prepare(folder)
        #expect(result.popup == nil)
        #expect(result.options == nil)
        #expect(!(try text(folder, ChromeExtension.record).contains("plume-worker")))
    }

    @Test(arguments: [
        ("script-src 'self'", "script-src 'self'; connect-src * data: blob: filesystem: chrome-extension:"),
        (nil, "script-src 'self'; connect-src * data: blob: filesystem: chrome-extension:"),
        (
            "script-src 'self' HTTP://localhost:* http://127.0.0.1:8080; connect-src http://localhost:*",
            "script-src 'self'; connect-src http://localhost:* https://plume-extension.invalid"
        ),
        ("connect-src FILE: file:///* *", "connect-src * https://plume-extension.invalid"),
        ("default-src * file:", "default-src *; connect-src * https://plume-extension.invalid"),
        ("connect-src 'none'", "connect-src https://plume-extension.invalid"),
        (
            "default-src 'self'; Connect-Src https://a.example",
            "default-src 'self'; Connect-Src https://a.example https://plume-extension.invalid"
        ),
    ])
    func `Page policies always name their connections, without files`(before: String?, after: String) {
        #expect(ChromeExtension.connecting(before) == after)
    }

    @Test func `Pages keep bytes in other encodings`() throws {
        let page = Data("<!DOCTYPE html><p>".utf8) + Data([0x82, 0xa0, 0xff])
        let changed = try #require(ChromeExtension.supported(page))
        #expect(changed.suffix(3) == Data([0x82, 0xa0, 0xff]))
        #expect(changed.starts(with: Data("<!DOCTYPE html><script src=\"/plume-support.js\"></script><p>".utf8)))
        #expect(ChromeExtension.supported(Data([0xff, 0xfe, 0x3c, 0x00])) == nil)
    }

    /// Chromium would start a program on this Mac for an extension that has this permission.
    @Test(arguments: ["nativeMessaging", "management"])
    func `Reach beyond the browser is taken out, wherever it was asked for`(name: String) throws {
        for place in ["permissions", "optional_permissions"] {
            let folder = try folder([
                "manifest.json": """
                {"manifest_version": 3, "name": "Garden", "version": "1", "\(place)": ["storage", "\(name)"]}
                """
            ])
            defer { try? FileManager.default.removeItem(at: folder) }
            let result = try prepare(folder)
            #expect(!result.permissions.contains(name) && !result.optionalPermissions.contains(name))
            let changed = try manifest(folder)
            #expect((changed["permissions"] as? [String] ?? []) == ["storage"])
            #expect((changed["optional_permissions"] as? [String] ?? []).isEmpty)
        }
    }

    private func manifest(_ folder: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: folder.appending(path: ChromeExtension.record))
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func version(_ permissions: [String] = [], sites: [String] = []) -> ChromeExtension {
        ChromeExtension(
            id: id, name: "Garden", version: "1", summary: "", permissions: permissions, sites: sites, popup: nil,
            options: nil, icon: nil)
    }

    @Test(arguments: [
        (["https://*/*"], ["*://*/*"], true), (["*://*/*"], ["<all_urls>"], true),
        (["*://*/*"], ["https://a.example/*"], false),
        (["https://*.example.com/*"], ["https://a.example.com/*"], false),
        (["https://a.example/*"], ["http://a.example/*"], true),
        (["https://a.example/*"], ["https://*.a.example/*"], true), (["<all_urls>"], ["https://*/*"], false),
    ])
    func `An update asks again only when it reaches further`(before: [String], after: [String], asks: Bool) {
        #expect(version(sites: after).wantsMore(than: version(sites: before)) == asks)
    }

    @Test func `An update that adds a click’s access asks again`() {
        #expect(version(["activeTab"]).wantsMore(than: version(["storage"])))
        #expect(!version(["alarms", "storage"]).wantsMore(than: version(["storage"])))
    }

    @Test func `Every policy in a list names its connections`() {
        let policy = ChromeExtension.connecting("script-src 'self', connect-src https://a.example file:")
        #expect(
            policy == "script-src 'self'; connect-src * data: blob: filesystem: chrome-extension:, "
                + "connect-src https://a.example https://plume-extension.invalid")
    }

    @Test func `A page full of unfinished comments stays quick`() throws {
        let page = Data((String(repeating: "<!-- ", count: 60_000) + "<head>").utf8)
        let time = try ContinuousClock().measure { _ = try #require(ChromeExtension.supported(page)) }
        #expect(time < .seconds(1), "It took \(time)")
    }

    @Test func `Content scripts lose this Mac’s files`() throws {
        let folder = try folder([
            "manifest.json": """
            {"manifest_version": 3, "name": "Garden", "version": "1", "content_scripts": [
              {"matches": ["FILE:///*"], "js": ["a.js"]}, {"matches": ["https://a.example/*", "file:///*"], "js": ["a.js"]}]}
            """
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try prepare(folder)
        let scripts = try #require(manifest(folder)["content_scripts"] as? [[String: Any]])
        #expect(scripts.compactMap { $0["matches"] as? [String] } == [["https://a.example/*"]])
    }

    @Test func `Withheld access is named, and nothing else is`() throws {
        let folder = try folder([
            "manifest.json": """
            {"manifest_version": 3, "name": "Garden", "version": "1", "permissions": ["nativeMessaging", "tabs"],
             "optional_permissions": ["management", "activeTab"]}
            """
        ])
        defer { try? FileManager.default.removeItem(at: folder) }
        let result = try prepare(folder)
        #expect(result.withheld == ["management", "nativeMessaging"])
        #expect(result.permissions == ["tabs"] && result.optionalPermissions == ["activeTab"])
        #expect(try (manifest(folder)["plume"] as? [String: Any])?["native"] as? Bool == true)
        #expect(result.with(ChromeChoice()).withheld == result.withheld)
    }

    @Test(arguments: [
        ("<all_urls>", true), ("*://*/*", true), ("https://*/account*", true), ("https://*:8443/*", true),
        ("*://*.com/*", true), ("https://*.example.com/*", false), ("https://example.com/*", false),
    ])
    func `A pattern without a site counts as every website`(pattern: String, everywhere: Bool) {
        #expect(ChromeExtension.isEverywhere(pattern) == everywhere)
    }

    /// Whatever another program adds, changes or hides must give another digest.
    @Test func `A digest names the exact files`() throws {
        let folder = try folder(["plume-manifest.json": "{}", "js/a.js": "1", "\u{e9}.js": "2"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try ChromeExtension.digest(of: folder)
        #expect(before.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        // The engine writes this one, and Chromium its own indexes.
        for name in ["manifest.json", "_metadata/rules"] {
            let file = folder.appending(path: name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
        #expect(try ChromeExtension.digest(of: folder) == before)
        for (name, body) in [("js/a.js", "2"), ("js/manifest.json", "{}"), (".hidden.js", "1")] {
            let file = folder.appending(path: name)
            let old = try? Data(contentsOf: file)
            try Data(body.utf8).write(to: file)
            #expect(try ChromeExtension.digest(of: folder) != before, "\(name)")
            if let old { try old.write(to: file) } else { try FileManager.default.removeItem(at: file) }
        }
        #expect(try ChromeExtension.digest(of: folder) == before)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "b.js"), withDestinationURL: folder.appending(path: "js/a.js"))
        #expect(throws: ChromeExtension.Failure.manifest) { try ChromeExtension.digest(of: folder) }
    }
}
