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

        let data = try Data(contentsOf: folder.appending(path: "manifest.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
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
            (#"{"manifest_version": 3, "version": "1"}"#, .manifest), ("[]", .manifest), ("{", .manifest),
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
        let data = try Data(contentsOf: folder.appending(path: "manifest.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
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
        #expect(!(try text(folder, "manifest.json").contains("plume-worker")))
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
}
