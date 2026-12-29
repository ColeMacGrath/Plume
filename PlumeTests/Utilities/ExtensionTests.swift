import Foundation
import Synchronization
import Testing
import WebKit

@testable import Plume

/// Exercises the extension boundary without opening an installed extension.
@MainActor struct ExtensionTests {
    private let blocker = Self.sample("uBlock Origin Lite", "net.raymondhill.uBlock-Origin-Lite", "WY4R6PNRF6")
    private let video = Self.sample("SponsorBlock", "app.ajay.sponsor.macos", "2PCQH7P6MB", plugin: "extension")

    private static func sample(
        _ name: String, _ identifier: String, _ developer: String, plugin: String = "Extension"
    ) -> BrowserAddon {
        let application = URL(filePath: "/Applications/\(name).app", directoryHint: .isDirectory)
        return BrowserAddon(
            application: application,
            plugin: application.appending(path: "Contents/PlugIns/\(name).appex", directoryHint: .isDirectory),
            applicationID: identifier, pluginID: identifier + "." + plugin, developer: developer)!
    }

    @Test func `Identifiers that could change a signature rule are refused`() {
        let folder = URL(filePath: "/Applications/Fern.app", directoryHint: .isDirectory)
        func addon(_ application: String, _ plugin: String, _ developer: String) -> BrowserAddon? {
            BrowserAddon(
                application: folder, plugin: folder, applicationID: application, pluginID: plugin,
                developer: developer)
        }
        #expect(addon("example.fern", "example.fern.web", "ABCDE12345")?.name == "Fern")
        #expect(addon("example.fern", "example.fern.web", "ABCDE1234\"") == nil)
        #expect(addon("example.fern", "example.fern.web", "ABCDE") == nil)
        #expect(addon("example.fern\" or true", "example.fern\" or true.web", "ABCDE12345") == nil)
        #expect(addon("example.fern", "example.moss.web", "ABCDE12345") == nil)
        #expect(addon("example.fern", "example.fern", "ABCDE12345") == nil)
        #expect(addon("", ".web", "ABCDE12345") == nil)
        #expect(blocker.record == "blocker" && video.record == "video")
        // The same identifier from another team never inherits an earlier approval.
        #expect(Self.sample("uBlock Origin Lite", blocker.applicationID, "ABCDE12345").record != "blocker")
    }

    /// Another developer’s app with the same identifier must never open what the first one saved.
    @Test func `Each developer’s extension keeps its own data`() {
        let copy = Self.sample("uBlock Origin Lite", blocker.applicationID, "ABCDE12345")
        #expect(copy.pluginID == blocker.pluginID)
        // Allowed before names had developers, so everything it saved stays with it, even after a new review.
        var names: [String: String] = [:]
        #expect(blocker.storageName(known: true, in: &names) == blocker.pluginID)
        #expect(blocker.storageName(known: false, in: &names) == blocker.pluginID)
        #expect(copy.storageName(known: false, in: &names) == copy.id)
        #expect(copy.storageName(known: true, in: &names) == copy.id)
        // Both were allowed before, and only one can own the old name.
        names = [:]
        #expect(copy.storageName(known: true, in: &names) == copy.pluginID)
        #expect(blocker.storageName(known: true, in: &names) == blocker.id)
        // A damaged record opens nothing else.
        names = [video.id: blocker.id]
        #expect(video.storageName(known: false, in: &names) == video.id)
    }

    @Test func `Discovery skips apps that are unsigned, linked, malformed or not Safari extensions`() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ fields: [String: Any], to bundle: URL) throws {
            let contents = bundle.appending(path: "Contents", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
        }
        for (name, point) in [("Moss", "com.apple.Safari.web-extension"), ("Reed", "com.apple.widgetkit-extension")] {
            let application = root.appending(path: name + ".app", directoryHint: .isDirectory)
            try write(["CFBundleIdentifier": "example." + name], to: application)
            try write(
                [
                    "CFBundleIdentifier": "example." + name + ".web",
                    "NSExtension": ["NSExtensionPointIdentifier": point],
                ], to: application.appending(path: "Contents/PlugIns/Web.appex", directoryHint: .isDirectory))
        }
        let broken = root.appending(path: "Broken.app/Contents/PlugIns/Web.appex/Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("not a list".utf8).write(to: broken.appending(path: "Info.plist"))
        try FileManager.default.createSymbolicLink(
            at: root.appending(path: "Linked.app"), withDestinationURL: root.appending(path: "Moss.app"))
        #expect(await BrowserAddon.installed(in: root).isEmpty)
        #expect(await BrowserAddon.installed(in: root.appending(path: "Missing")).isEmpty)
    }

    @Test func `Only installed extensions are listed and a removed one keeps its approval`() async throws {
        let id = UUID()
        let key = "addons.\(id.uuidString).blocker"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let database = LocalStorage(temporary: true)
        let grant = try await database.protectApproval(
            ExtensionRights(permissions: ["storage"], sites: []), addon: blocker, space: id)
        let results = Mutex<[BrowserAddon]>([])
        let host = ExtensionHost(profile: id, store: .nonPersistent(), approvals: database) {
            results.withLock { $0 }
        }
        #expect(host.installed == nil && host.states.isEmpty && !host.pending)
        await host.refresh()
        #expect(host.installed == [] && host.states.isEmpty)
        UserDefaults.standard.set(grant, forKey: key)
        results.withLock { $0 = [blocker, video] }
        await host.refresh()
        #expect(host.installed == [blocker, video])
        #expect(host.states == [blocker: .waiting, video: .off])
        #expect(host.pending)
        results.withLock { $0 = [video] }
        await host.refresh()
        #expect(host.states == [video: .off] && !host.pending)
        #expect(UserDefaults.standard.data(forKey: key) == grant)
        try host.beginClearing()
        defer { host.endClearing() }
        _ = await host.eraseProviderData()
        #expect(UserDefaults.standard.data(forKey: key) == nil)
        #expect(
            await !database.acceptsApproval(
                grant, for: ExtensionRights(permissions: ["storage"], sites: []), addon: blocker, space: id))
    }

    /// An old copy of the preferences must not grant access that someone took back.
    @Test func `A withdrawal the Keychain refuses is repeated`() async throws {
        let id = UUID()
        let key = "addons.\(id.uuidString).blocker"
        defer {
            DecisionReceipt.refuse(id, false)
            UserDefaults.standard.removeObject(forKey: key)
        }
        let rights = ExtensionRights(permissions: ["storage"], sites: [])
        let database = LocalStorage(temporary: true)
        let grant = try await database.protectApproval(rights, addon: blocker, space: id)
        UserDefaults.standard.set(grant, forKey: key)
        let found = [blocker]
        let host = ExtensionHost(profile: id, store: .nonPersistent(), approvals: database) { found }
        await host.refresh()
        #expect(host.states == [blocker: .waiting])
        DecisionReceipt.refuse(id, true)
        await host.disable(blocker)
        #expect(host.states == [blocker: .failed] && UserDefaults.standard.data(forKey: key) == Data())
        try host.beginClearing()
        #expect(await !host.eraseProviderData())
        host.endClearing()

        // The next start knows that something is left, and never takes it for an approval.
        let next = ExtensionHost(profile: id, store: .nonPersistent(), approvals: database) { found }
        #expect(next.pending)
        await next.refresh()
        #expect(next.states == [blocker: .off] && UserDefaults.standard.data(forKey: key) == Data())
        DecisionReceipt.refuse(id, false)
        await next.refresh()
        #expect(UserDefaults.standard.object(forKey: key) == nil)
        #expect(await !database.acceptsApproval(grant, for: rights, addon: blocker, space: id))
    }

    @Test func `Access Plume doesn't offer is named instead of failing silently`() {
        let rights = ExtensionRights(permissions: ["cookies", "native\u{202E}Messaging", "storage"], sites: [])
        #expect(!rights.supported)
        #expect(rights.unavailable == ["cookies", "nativeMessaging"])
        #expect(ExtensionRights(permissions: ["storage"], sites: []).unavailable.isEmpty)
    }

    @Test func `Empty windows defer extension setup but keep an existing host for revalidation`() async throws {
        let id = UUID()
        let storage = try #require(WebKitStorage(identifier: id))
        let space = SpacesModel(storage: storage, identifier: id)
        #expect(space.activityHost(displayingPage: false) == nil)
        #expect(storage.existingExtensions == nil)
        do {
            let host = try #require(space.activityHost(displayingPage: true))
            #expect(space.activityHost(displayingPage: false) === host)
            #expect(space.extensions === host)
        }
        try await space.remove()
        #expect(space.activityHost(displayingPage: false) == nil)
        #expect(space.activityHost(displayingPage: true) == nil)
        let temporary = SpacesModel(storage: WebKitStorage())
        #expect(temporary.activityHost(displayingPage: true) == nil)
    }

    @Test func `Options are bound to one loaded context and retire on close`() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = """
            {"manifest_version":3,"name":"Options","version":"1.0","description":"Offline settings",
             "options_ui":{"page":"settings.html"}}
            """
        try Data(manifest.utf8).write(to: root.appending(path: "manifest.json"))
        try Data("<title>Options</title>".utf8).write(to: root.appending(path: "settings.html"))
        let plugin = try await WKWebExtension(resourceBaseURL: root)
        let context = WKWebExtensionContext(for: plugin)
        context.baseURL = try #require(ExtensionHost.origin())
        context.hasAccessToPrivateData = false
        let owner = WKWebExtensionController(configuration: .nonPersistent())
        let other = WKWebExtensionController(configuration: .nonPersistent())
        #expect(ExtensionOptions(context: context, controller: owner) == nil)
        try owner.load(context)
        defer { try? owner.unload(context) }
        #expect(ExtensionOptions(context: context, controller: other) == nil)
        let problems = context.errors.map { $0.localizedDescription }
        try #require(problems == [])
        try #require(context.webExtensionController === owner)
        try #require(context.webViewConfiguration != nil)
        let windows = ExtensionWindows()
        await #expect(throws: URLError.self) {
            try await windows.webExtensionController(owner, openOptionsPageFor: context)
        }
        await #expect(throws: URLError.self) {
            try await windows.webExtensionController(other, openOptionsPageFor: context)
        }
        #expect(context.isLoaded && context.errors.isEmpty)
        let address = try #require(context.optionsPageURL)
        try #require(owner.extensionContext(for: address) === context)
        let anchor = try #require(URL(string: address.absoluteString + "#advanced"))
        #expect(ExtensionOptions.verifiedURL(nil, context: context, controller: owner) == address)
        #expect(ExtensionOptions.verifiedURL(anchor, context: context, controller: owner) == anchor)
        #expect(ExtensionOptions.verifiedURL(anchor, context: context, controller: other) == nil)
        let foreign = WKWebExtensionContext(for: plugin)
        foreign.baseURL = try #require(ExtensionHost.origin())
        let otherPage = address.deletingLastPathComponent().appending(path: "help.html")
        let forbidden = [
            otherPage,
            try #require(URL(string: address.absoluteString + "?redirect=https://example.com")),
            try #require(URL(string: address.absoluteString + "#%00")),
            try #require(URL(string: address.absoluteString + "#" + String(repeating: "a", count: 257))),
            try #require(URL(string: "https://example.com/settings.html")),
            foreign.baseURL.appending(path: "settings.html"),
        ]
        for url in forbidden {
            #expect(ExtensionOptions.verifiedURL(url, context: context, controller: owner) == nil)
            #expect(ExtensionOptions(context: context, controller: owner, requested: url) == nil)
        }
        let options = try #require(ExtensionOptions(context: context, controller: owner, requested: anchor))
        #expect(options.accepts(address))
        #expect(options.show(nil))
        #expect(!options.show(otherPage))
        #expect(options.webView(for: context) != nil)
        #expect(options.webView(for: foreign) == nil)
        #expect(options.url(for: context) == anchor)
        #expect(options.url(for: foreign) == nil)
        #expect(!options.accepts(nil))
        #expect(!options.accepts(URL(string: "https://example.com/settings.html")))
        #expect(!options.accepts(ExtensionHost.origin()))
        let window = UUID()
        let store = FakeTabStore()
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        let temporary = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        await temporary.restore(UUID())
        #expect(!temporary.openSettings(blocker, page: options))
        await tabs.restore(window)
        let start = try #require(tabs.session.selection)
        #expect(tabs.openSettings(blocker, page: options))
        let settings = try #require(tabs.session.selection)
        #expect(settings != start)
        #expect(tabs.current == nil)
        #expect(tabs.selected?.address == nil)
        #expect(tabs.settingsPage === options)
        #expect(tabs.document(settings) == nil)
        #expect(!tabs.openSettings(blocker, page: options))
        tabs.togglePin()
        tabs.toggleAwake()
        #expect(tabs.selected?.pinned == false)
        #expect(tabs.selected?.keepAwake == false)
        tabs.select(start)
        #expect(tabs.settingsPage == nil)
        #expect(tabs.selectSettings(blocker))
        #expect(tabs.settingsPage === options)
        await tabs.flush()
        let saved = try #require(try await store.load(window))
        #expect(saved.tabs.map { $0.id } == [start])
        #expect(saved.selection == start)
        options.retire()
        #expect(!tabs.selectSettings(blocker))
        #expect(tabs.session.selection == start)
        #expect(!tabs.canReopen)
        #expect(!options.accepts(address))
        #expect(options.content.isHidden)
        #expect(options.webView(for: context) == nil)
    }

    @Test func `Background and settings pages share the space's website data`() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "manifest.json": """
            {"manifest_version":3,"name":"Shared","version":"1.0","description":"Offline storage",
             "background":{"scripts":["background.js"],"persistent":false},
             "options_ui":{"page":"settings.html"}}
            """,
            "background.js": """
            browser.runtime.onMessage.addListener((message, sender, reply) => {
                localStorage.setItem('garden', message);
                reply('saved');
            });
            """,
            "settings.html": "<title>Waiting</title><script src='settings.js'></script>",
            "settings.js": """
            browser.runtime.sendMessage('fern').then(
                () => { document.title = localStorage.getItem('garden') ?? 'separate'; },
                () => { document.title = 'unanswered'; });
            """,
        ]
        for (name, text) in files { try Data(text.utf8).write(to: root.appending(path: name)) }
        let plugin = try await WKWebExtension(resourceBaseURL: root)
        let id = UUID()
        let storage = try #require(WebKitStorage(identifier: id))
        do {
            let host = try #require(storage.extensions)
            let shared = try #require(host.controller.configuration.defaultWebsiteDataStore)
            let context = WKWebExtensionContext(for: plugin)
            context.baseURL = try #require(ExtensionHost.origin())
            context.hasAccessToPrivateData = false
            try host.controller.load(context)
            defer { try? host.controller.unload(context) }
            #expect(shared !== WKWebsiteDataStore.default())
            #expect(context.webViewConfiguration?.websiteDataStore === shared)
            let options = try #require(ExtensionOptions(context: context, controller: host.controller))
            defer { options.retire() }
            let page = try #require(options.content as? WKWebView)
            #expect(page.configuration.websiteDataStore === shared)
            let end = ContinuousClock.now + .seconds(10)
            while page.title?.isEmpty != false || page.title == "Waiting", .now < end {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(page.title == "fern")
        }
        try await storage.remove()
    }

    @Test func `Settings refuse a provider whose pages use another space's website data`() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = """
            {"manifest_version":3,"name":"Options","version":"1.0","description":"Offline settings",
             "options_ui":{"page":"settings.html"}}
            """
        try Data(manifest.utf8).write(to: root.appending(path: "manifest.json"))
        try Data("<title>Options</title>".utf8).write(to: root.appending(path: "settings.html"))
        let configuration = WKWebExtensionController.Configuration.nonPersistent()
        configuration.defaultWebsiteDataStore = .nonPersistent()
        // macOS 27 copies the default store here by itself, so name a different one.
        let pages = WKWebViewConfiguration()
        pages.websiteDataStore = .nonPersistent()
        configuration.webViewConfiguration = pages
        let controller = WKWebExtensionController(configuration: configuration)
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: root))
        context.baseURL = try #require(ExtensionHost.origin())
        try controller.load(context)
        defer { try? controller.unload(context) }
        #expect(ExtensionOptions(context: context, controller: controller) == nil)
    }

    @Test func `Popup uses the exposed document even when its leading edge is clipped`() throws {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 400))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(
            frame: NSRect(x: -120, y: 0, width: 840, height: 400), configuration: configuration)
        content.addSubview(page)
        let clipped = try #require(ExtensionWindows.popupAnchor(for: page, in: content))
        #expect(content.bounds.contains(clipped))
        page.obscuredContentInsets = NSEdgeInsets(top: 0, left: 250, bottom: 0, right: 0)
        let anchor = try #require(ExtensionWindows.popupAnchor(for: page, in: content))
        #expect(anchor.minX > 130)
        #expect(content.bounds.contains(anchor))
        page.frame.origin.x = -900
        #expect(ExtensionWindows.popupAnchor(for: page, in: content) == nil)
    }

    @Test func `A permission change invalidates the old grant`() throws {
        let grant = ExtensionRights(permissions: ["storage"], sites: ["https://birds.example/*"])
        #expect(grant.matches(grant))
        #expect(!grant.matches(nil))
        #expect(!ExtensionRights(permissions: ["scripting", "storage"], sites: grant.sites).matches(grant))
        #expect(!ExtensionRights(permissions: grant.permissions, sites: ["<all_urls>"]).matches(grant))
        #expect(!ExtensionRights(permissions: ["nativeMessaging"], sites: []).supported)
        #expect(!ExtensionRights(permissions: [], sites: ["https://a.example/\u{202E}"]).supported)
        #expect(!ExtensionRights(permissions: [], sites: Array(repeating: "*://*/*", count: 65)).supported)
        let first = try #require(ExtensionHost.origin())
        let next = try #require(ExtensionHost.origin())
        #expect(first.host() != next.host())
        #expect(first.scheme == "safari-web-extension")
        #expect(WebKitStorage().extensions == nil)
    }

    @Test func `A tiny local extension cannot request more access or send native messages`() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = """
            {"manifest_version":3,"name":"Fixture","version":"1.0","description":"Offline permissions",
             "permissions":["storage"]}
            """
        try Data(manifest.utf8).write(to: root.appending(path: "manifest.json"))
        let plugin = try await WKWebExtension(resourceBaseURL: root)
        let context = WKWebExtensionContext(for: plugin)
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let windows = ExtensionWindows()
        controller.delegate = windows
        try controller.load(context)
        defer { try? controller.unload(context) }
        try #require(context.errors.isEmpty)
        #expect(context.optionsPageURL == nil)
        #expect(ExtensionOptions(context: context, controller: controller) == nil)
        let answer = await windows.webExtensionController(
            controller, promptForPermissions: plugin.requestedPermissions,
            in: nil, for: context)
        #expect(answer.0.isEmpty)
        #expect(!context.hasAccessToPrivateData)
        await #expect(throws: URLError.self) {
            _ = try await windows.webExtensionController(
                controller, sendMessage: "fixture",
                toApplicationWithIdentifier: nil, for: context)
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.webExtensionController = controller
        let page = WKWebView(frame: .zero, configuration: configuration)
        windows.opened(page, in: UUID())
        windows.select(page, focused: true)
        windows.changed([.URL, .title, .loading], in: page)
        #expect(windows.webExtensionController(controller, openWindowsFor: context).count == 1)
        #expect(windows.webExtensionController(controller, focusedWindowFor: context) != nil)
        windows.closed(page)
        #expect(windows.webExtensionController(controller, openWindowsFor: context).isEmpty)
    }

    @Test func `Copied changed and plaintext extension approvals all fail closed`() async throws {
        let database = LocalStorage(temporary: true)
        let profile = UUID()
        let rights = ExtensionRights(permissions: ["storage"], sites: [])
        let record = try await database.protectApproval(rights, addon: blocker, space: profile)
        #expect(await database.acceptsApproval(record, for: rights, addon: blocker, space: profile))
        #expect(await !database.acceptsApproval(record, for: rights, addon: video, space: profile))
        #expect(await !database.acceptsApproval(record, for: rights, addon: blocker, space: UUID()))
        let changed = ExtensionRights(permissions: ["storage", "scripting"], sites: [])
        #expect(await !database.acceptsApproval(record, for: changed, addon: blocker, space: profile))
        var corrupt = record
        corrupt[corrupt.startIndex] ^= 1
        let plaintext = try JSONEncoder().encode(rights)
        for bytes in [plaintext, corrupt, Data(), Data(repeating: 1, count: 65565)] {
            #expect(await !database.acceptsApproval(bytes, for: rights, addon: blocker, space: profile))
        }
    }

    @Test func `Revocation forgets only this space even when no page is open`() async throws {
        let a = UUID()
        let b = UUID()
        let names = [a, b].map { "addons.\($0.uuidString).blocker" }
        defer { for key in names { UserDefaults.standard.removeObject(forKey: key) } }
        let database = LocalStorage(temporary: true)
        let rights = ExtensionRights(permissions: ["storage"], sites: [])
        let grant = try await database.protectApproval(rights, addon: blocker, space: b)
        let first = try await database.protectApproval(rights, addon: blocker, space: a)
        UserDefaults.standard.set(first, forKey: names[0])
        UserDefaults.standard.set(grant, forKey: names[1])
        let addon = blocker
        let host = ExtensionHost(profile: a, store: .nonPersistent(), approvals: database) { [addon] }
        #expect(host.pending)
        await host.refresh()
        #expect(host.states[blocker] == .waiting)
        await host.disable(blocker)
        try host.retireOrigins()
        #expect(host.states[blocker] == .off)
        #expect(UserDefaults.standard.data(forKey: names[0]) == nil)
        #expect(UserDefaults.standard.data(forKey: names[1]) == grant)
    }

    @Test(arguments: [true, false])
    func `A restored page waits for the rules and fails closed if compilation fails`(success: Bool) async throws {
        var entered = false
        var release = false
        let compiler = StarterRules {
            entered = true
            while !release { try Task.checkCancellation(); await Task.yield() }
            return success ? await StarterRules.shared.rules() : nil
        }
        let address = try #require(AddressInput.destination("birds.example/"))
        let page = WebKitPage(
            restoration: PageRestoration(address: address), starter: compiler, simulated: "<p>Twin</p>")
        defer { release = true; page.close() }
        var answer: Bool?
        let view = try #require(page.open { answer = $0 } as? WKWebView)
        let start = ContinuousClock.now + .seconds(5)
        while !entered && .now < start { await Task.yield() }
        try #require(entered)
        #expect(view.url == nil)
        #expect(!view.isLoading)
        #expect(answer == nil)
        release = true
        let end = ContinuousClock.now + .seconds(10)
        while answer == nil && .now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(answer == success)
        #expect(view.url == (success ? address.url : nil))
    }
}
