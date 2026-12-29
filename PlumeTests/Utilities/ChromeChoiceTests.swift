import AppKit
import Foundation
import Testing

@testable import Plume

/// Tries to give a Chrome extension more than the person allowed, without Chromium.
struct ChromeChoiceTests {
    private final class Window: ChromeWindow {
        var visiblePage: PageNavigation?
        func place(of page: PageNavigation) -> (index: Int, pinned: Bool)? { (0, false) }
        func openTab(_ address: WebAddress?, selecting: Bool) -> UUID? { UUID() }
        func holds(tab: UUID) -> Bool { false }
        func close(tab: UUID) {}
        func show(_ page: PageNavigation) {}
        func close(_ page: PageNavigation) {}
        func openPage(_ path: String, of extension: ChromeExtension) -> UUID? { openTab(nil, selecting: true) }
    }

    private let id = String(repeating: "abcdefgh", count: 4)
    private let tabs = ChromeTabs()
    private let window = Window()
    private let page = PageNavigation()

    private func details(_ permissions: [String], optional: [String] = [], sites: [String] = []) -> ChromeExtension {
        var details = ChromeExtension(
            id: id, name: "Garden", version: "1", summary: "", permissions: permissions, sites: [], popup: nil,
            options: nil, icon: nil)
        details.optionalPermissions = optional
        details.optionalSites = sites
        return details
    }

    private func start(_ details: ChromeExtension) {
        tabs.find = { $0 == details.id ? details : nil }
        let identity = UUID()
        window.visiblePage = page
        tabs.register(window, id: identity)
        tabs.opened(page, id: 7, window: identity, space: "home") { _ in }
        tabs.select(page, focused: true)
    }

    private func ask(_ method: String, _ values: [Any], page: Bool = true) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: values)
        let reply = await tabs.answer(method, body, from: id, in: "home", page: page)
        return try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    @Test(arguments: [
        "{}", #"{"userScripts": 1}"#, #"{"userScripts": "true"}"#, #"{"userScripts": null}"#,
        #"{"userScripts": [true]}"#, #"{"userscripts": true}"#, #"{"enabled": true, "UserScripts": true}"#,
    ])
    func `A damaged record never allows scripts`(json: String) throws {
        let choice = try JSONDecoder().decode(ChromeChoice.self, from: Data(json.utf8))
        #expect(!choice.userScripts)
        #expect(choice.permissions.isEmpty && choice.origins.isEmpty)
    }

    @Test func `A damaged switch reads as off`() throws {
        #expect(try JSONDecoder().decode(ChromeChoice.self, from: Data("{}".utf8)).enabled)
        #expect(try !JSONDecoder().decode(ChromeChoice.self, from: Data(#"{"enabled": 7}"#.utf8)).enabled)
    }

    @Test func `A list saved before the switches still opens, with everything refused`() throws {
        let saved = """
            [{"details": {"id": "\(id)", "name": "Garden", "version": "1", "summary": "", "sites": [],
              "permissions": ["userScripts"]}, "events": ["tabs.onUpdated"]}]
            """
        let item = try #require(JSONDecoder().decode([ChromeStore.Item].self, from: Data(saved.utf8)).first)
        #expect(item.choice == ChromeChoice())
        #expect(item.form < ChromeStore.form)
        #expect(item.details.wantsUserScripts)
        let again = try JSONDecoder().decode(ChromeStore.Item.self, from: JSONEncoder().encode(item))
        #expect(again == item)
    }

    /// Neither place in the manifest may name the permission, and a developer can’t forge Plume’s own record.
    @Test(arguments: ["permissions", "optional_permissions"])
    func `Chromium never hears that an extension wants scripts`(place: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = """
            {"manifest_version": 3, "name": "Garden", "version": "1", "\(place)": ["userScripts", "storage"],
             "plume": {"permissions": ["userScripts", "debugger"], "optional_permissions": ["proxy"]}}
            """
        let file = folder.appending(path: "manifest.json")
        try Data(manifest.utf8).write(to: file)
        let result = try ChromeExtension.prepare(folder, id: id, key: Data([1]), script: Data(), chromium: 156)
        #expect(result.wantsUserScripts)
        let prepared = folder.appending(path: ChromeExtension.record)
        let changed = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: prepared)) as? [String: Any])
        let record = try #require(changed["plume"] as? [String: Any])
        for lists in [changed, record] {
            for key in ["permissions", "optional_permissions", "host_permissions"] {
                let names = lists[key] as? [String] ?? []
                #expect(Set(names).isDisjoint(with: ["userScripts", "debugger", "proxy"]))
            }
        }
        #expect(record["userScripts"] as? Bool == true)
    }

    /// Chromium would apply a site that the review cut off.
    @Test(arguments: ["host_permissions", "optional_host_permissions", "matches"])
    func `A site the review can’t show refuses the extension`(place: String) throws {
        let long = "https://" + String(repeating: "a", count: 600) + ".example/*"
        let many = (0...4096).map { "https://a\($0).example/*" } + ["<all_urls>"]
        for sites: [Any] in [[long], many, ["https://a.example/*", 7], ["https://a.example/\u{202e}*"]] {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            var manifest: [String: Any] = ["manifest_version": 3, "name": "Garden", "version": "1"]
            manifest[place == "matches" ? "content_scripts" : place] = place == "matches" ? [["matches": sites]] : sites
            try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appending(path: "manifest.json"))
            #expect(throws: ChromeExtension.Failure.manifest) {
                try ChromeExtension.prepare(folder, id: id, key: Data([1]), script: Data(), chromium: 156)
            }
        }
    }

    @Test func `An extension that never asked can’t be given scripts`() async {
        let store = ChromeStore.sample(reviewing: false)
        await #expect(throws: ChromeStore.Refusal.unavailable) {
            try await store.setUserScripts(String(repeating: "b", count: 32), true)
        }
        #expect(store.items.allSatisfy { !$0.choice.userScripts })
    }

    @Test(arguments: [
        "chooseExtension", "userScripts", "userScripts.allow", "runtime.setUserScripts", "permissions.grant",
        "permissions.allow", "management.setEnabled", "store.setUserScripts",
    ])
    func `No request reaches the switches`(method: String) async throws {
        start(details(["userScripts", "management"]))
        var asked = 0
        tabs.decide = { _ in
            asked += 1
            return true
        }
        #expect(try await ask(method, [id, ["userScripts": true]])["error"] != nil)
        #expect(asked == 0)
    }

    @Test func `Asking for scripts is refused without a question`() async throws {
        for details in [details([], optional: ["tabs"]), details(["userScripts"], optional: ["tabs"])] {
            start(details)
            tabs.decide = { _ in
                Issue.record("The question must not appear.")
                return true
            }
            let reply = try await ask("permissions.request", [["permissions": ["userScripts"]]])
            #expect(reply["value"] as? Bool != true)
            let mixed = try await ask("permissions.request", [["permissions": ["tabs", "userScripts"]]])
            #expect(mixed["value"] as? Bool == false)
        }
    }

    @Test func `Only a visible page may ask, and only for what its developer declared`() async throws {
        start(details(["storage"], optional: ["downloads"], sites: ["https://*.example.com/*"]))
        var seen: [ChromeTabs.Request] = []
        tabs.decide = {
            seen.append($0)
            return true
        }
        let wanted: [String: Any] = [
            "permissions": ["storage", "downloads"], "origins": ["https://a.example.com/*"],
        ]
        #expect(try await ask("permissions.request", [wanted], page: false)["error"] != nil)
        #expect(try await ask("permissions.request", [["permissions": ["history"]]])["error"] != nil)
        #expect(try await ask("permissions.request", [["origins": ["https://*/*"]]])["error"] != nil)
        #expect(try await ask("permissions.request", [["origins": ["http://a.example.com/*"]]])["error"] != nil)
        #expect(seen.isEmpty)
        #expect(try await ask("permissions.request", [wanted])["value"] as? Bool == true)
        #expect(seen.map(\.permissions) == [["downloads"]])
        #expect(seen.map(\.origins) == [["https://a.example.com/*"]])
        let twice = ["permissions": ["downloads", "downloads"]]
        _ = try await ask("permissions.request", [twice])
        #expect(seen.last?.permissions == ["downloads"])
    }

    @Test func `A refusal can’t be worn down`() async throws {
        start(details([], optional: ["downloads"]))
        var asked = 0
        tabs.decide = { _ in
            asked += 1
            return false
        }
        for _ in 0..<20 {
            #expect(try await ask("permissions.request", [["permissions": ["downloads"]]])["value"] as? Bool == false)
        }
        #expect(asked == 1)
    }

    @Test(arguments: [
        ("https://a.example/*", "https://a.example/*", true), ("https://a.example/*", "*://*/*", true),
        ("https://a.b.example/*", "https://*.b.example/*", true),
        ("https://b.example/*", "https://*.b.example/*", true),
        ("<all_urls>", "<all_urls>", true), ("https://*/*", "https://a.example/*", false),
        ("https://evilb.example/*", "https://*.b.example/*", false), ("*://a.example/*", "https://a.example/*", false),
        ("https://*.example/*", "https://a.example/*", false), ("https://a.example/*", "https://a.example/x", false),
        ("https://a.example:8443/*", "https://a.example:443/*", false), ("file:///*", "<all_urls>", false),
        ("https://a.example/* *://*/*", "https://a.example/*", false), ("chrome://settings/*", "*://*/*", false),
        ("https://a.example/\u{202E}moc.knab", "https://a.example/*", false),
    ])
    func `A site belongs to a pattern only when nothing of it reaches further`(
        inner: String, outer: String, fits: Bool
    ) {
        #expect(ChromeExtension.pattern(inner, isWithin: outer) == fits)
    }

    @Test(arguments: [
        ("Ctrl+Shift+Y", "⇧⌘Y"), ("MacCtrl+Shift+1", "⌃⇧1"), ("Alt+Shift+D", "⌥⇧D"), ("Command+Comma", "⌘,"),
        ("Shift+Y", nil), ("Y", nil), ("Ctrl+Y+Z", nil), ("Ctrl", nil), ("Ctrl+Delete", nil), ("", nil),
    ])
    func `Keys read as Chrome on a Mac reads them`(text: String, title: String?) {
        let keys = ChromeShortcut(text)
        #expect(keys?.title == title)
        #expect(keys == keys.flatMap { ChromeShortcut($0.text) })
    }

    @Test func `An extension can’t take the browser’s keys`() throws {
        let menu = NSMenu()
        let submenu = NSMenu()
        submenu.addItem(withTitle: "Moss", action: nil, keyEquivalent: "M")
        menu.addItem(withTitle: "Fern", action: nil, keyEquivalent: "").submenu = submenu
        for text in ["Ctrl+W", "Ctrl+Q", "Ctrl+C", "Ctrl+V", "Ctrl+T", "Ctrl+1", "Ctrl+Shift+M"] {
            #expect(try #require(ChromeShortcut(text)).isTaken(in: menu), "\(text)")
        }
        #expect(try !#require(ChromeShortcut("Ctrl+Shift+Y")).isTaken(in: menu))
    }

    private func store() throws -> (store: ChromeStore, file: URL) {
        let folder = URL.temporaryDirectory.appending(path: "Store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Installed.json")
        var items = [ChromeStore.Item(details: details(["tabs"]))]
        items[0].digest = "one"
        var second = ChromeStore.Item(
            details: ChromeExtension(
                id: String(repeating: "ponmlkji", count: 4), name: "Moss", version: "1", summary: "", permissions: [],
                sites: [], popup: nil, options: nil, icon: nil))
        second.choice.enabled = false
        items.append(second)
        try JSONEncoder().encode(items).write(to: file)
        return (ChromeStore(folder: folder, tabs: ChromeTabs()), file)
    }

    @Test func `Chromium hears only of extensions that are on, with their exact files`() throws {
        let (store, file) = try store()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(store.approvals == [ChromeApproval(id: id, digests: ["one"], choice: ChromeChoice())])
        store.engineStarted(running: [:], scripting: [])
        #expect(store.missing == [id])
        store.engineStarted(running: [id: "one"], scripting: [])
        #expect(store.missing.isEmpty)
    }

    @Test func `An extension the store withdraws turns off once and keeps its place`() async throws {
        let (store, file) = try store()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(await store.withdraw([id: nil]))
        #expect(store.withdrawn.isEmpty && store.approvals.count == 1)
        await store.withdraw([id: .removed])
        #expect(store.withdrawn.map(\.id) == [id])
        #expect(store.approvals.isEmpty && store.items.count == 2)
        store.acknowledgeWithdrawal()
        // The person may keep one that was only taken down, and Plume doesn’t turn it off again each day.
        try await store.setEnabled(id, true)
        await store.withdraw([id: .removed])
        #expect(store.withdrawn.isEmpty && store.approvals.count == 1)
        await store.withdraw([id: .harmful])
        #expect(store.withdrawn.count == 1 && store.approvals.isEmpty)
        await store.withdraw([id: .removed])
        await store.withdraw([:])
        await #expect(throws: ChromeStore.Refusal.unavailable) { try await store.setEnabled(id, true) }
        let saved = ChromeStore(folder: file.deletingLastPathComponent(), tabs: ChromeTabs())
        #expect(saved.items.first { $0.id == id }?.withdrawal == .harmful)
    }

    @Test func `A change that can’t be saved doesn’t happen`() async throws {
        let (store, file) = try store()
        let folder = file.deletingLastPathComponent()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path())
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path())
        await #expect(throws: ChromeStore.Refusal.storage) { try await store.setEnabled(id, false) }
        #expect(store.items.first { $0.id == id }?.choice.enabled == true)
    }
}
