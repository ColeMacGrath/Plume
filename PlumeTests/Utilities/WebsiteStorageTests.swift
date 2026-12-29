import Foundation
import Testing
import WebKit
@testable import Plume

/// Verifies real profile boundaries with synthetic cookies and no website requests.
@MainActor struct WebsiteStorageTests {
    private func cookie() throws -> HTTPCookie {
        try #require(
            HTTPCookie(properties: [
                .domain: "example.com", .path: "/", .name: "sample", .value: "offline",
                .expires: Date(timeIntervalSinceNow: 3600), .secure: "TRUE",
            ]))
    }

    private func data(_ space: SpacesModel) throws -> WKWebsiteDataStore {
        let engine = space.page(restoring: PageRestoration(address: nil))
        defer { engine.close() }
        let view = try #require(engine.open { _ in } as? WKWebView)
        return view.configuration.websiteDataStore
    }

    #if os(macOS)
        @Test func `A covered page refuses focus without disabling it after dismissal`() throws {
            let storage = WebKitStorage()
            let view = try #require(storage.makeView(configuration: WKWebViewConfiguration()))
            let page = try #require(view as? any ShieldedPage)
            let original = view.acceptsFirstResponder
            page.shielded = true
            #expect(!view.acceptsFirstResponder)
            page.shielded = false
            #expect(view.acceptsFirstResponder == original)
        }
    #endif

    #if os(macOS)
        @Test func `A page takes the keyboard only while nothing else has it`() throws {
            let web = try #require(WebKitStorage().makeView(configuration: WKWebViewConfiguration()))
            #if !PLUME_STORE
                let pages: [any ShieldedPage] = [try #require(web as? any ShieldedPage), ChromiumView()]
            #else
                let pages: [any ShieldedPage] = [try #require(web as? any ShieldedPage)]
            #endif
            for page in pages {
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
                    defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                let content = try #require(window.contentView)
                let field = NSTextField(string: "Draft")
                page.frame = content.bounds
                content.addSubview(page)
                content.addSubview(field)
                window.makeFirstResponder(field)
                let editor = window.firstResponder
                page.takeFreeInput()
                #expect(window.firstResponder === editor)
                window.makeFirstResponder(nil)
                page.shielded = true
                page.takeFreeInput()
                #expect(window.firstResponder === window)
                page.shielded = false
                page.isHidden = true
                page.takeFreeInput()
                #expect(window.firstResponder === window)
                page.isHidden = false
                page.takeFreeInput()
                #expect(window.firstResponder === page)
                // A question that covers the page takes the keyboard away from it.
                page.shielded = true
                #expect(window.firstResponder === window)
            }
        }
    #endif

    #if os(macOS)
        /// A meeting site can mute with Command-D in WebKit too.
        ///
        /// Protected keys never reach the page.
        @Test func `A page sees ordinary shortcuts before the menus`() async throws {
            let view = try #require(WebKitStorage().makeView(configuration: WKWebViewConfiguration()))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
            window.contentView?.addSubview(view)
            window.makeFirstResponder(view)
            view.loadHTMLString(
                "<script>window.seen = ''; onkeydown = e => { seen += e.key; e.preventDefault() }</script>",
                baseURL: nil)
            for _ in 0..<500 where view.isLoading { try await Task.sleep(for: .milliseconds(10)) }
            func press(_ key: String, _ code: UInt16) throws -> Bool {
                let event = try #require(
                    NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: key,
                        charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
                return view.performKeyEquivalent(with: event)
            }
            #expect(try press("d", 2))
            #expect(try press("l", 37))
            #expect(try press("f", 3))
            var seen: String?
            for _ in 0..<200 where seen != "df" {
                seen = try await view.callAsyncJavaScript("return seen", contentWorld: .page) as? String
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(seen == "df")
        }
    #endif

    @Test func `Zero cannot select a WebKit profile`() throws {
        let zero = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        #expect(WebKitStorage(identifier: zero) == nil)
    }

    @Test func `Ordinary launch repairs invalid preferences and opens only the selected profile`() async throws {
        let defaults = UserDefaults.standard
        let key = UUID().uuidString
        defer { defaults.removeObject(forKey: key) }
        defaults.set("00000000-0000-0000-0000-000000000000", forKey: key)
        _ = WindowSessions.regularSpace(key: key)
        let raw = try #require(defaults.string(forKey: key))
        let id = try #require(UUID(uuidString: raw))
        try #require(WebKitStorage(identifier: id) != nil)
        let selected = WindowSessions.regularSpace(key: key)
        let unused = (0..<99).map { _ in UUID() }
        let others = unused.compactMap { WebKitStorage(identifier: $0) }
        defer { withExtendedLifetime(others) {} }
        #expect(others.count == 99)
        // WebKit crashes when this list is the first thing a process asks of it. Plume itself never asks.
        _ = WKWebsiteDataStore.nonPersistent()
        #expect(!((await WKWebsiteDataStore.allDataStoreIdentifiers).contains(id)))
        try await withCleanup([id]) {
            #expect(try data(selected).identifier == id)
            let opened = await WKWebsiteDataStore.allDataStoreIdentifiers
            #expect(opened.contains(id))
            #expect(Set(unused).isDisjoint(with: opened))
            try await selected.remove()
        }
    }

    private func withCleanup(_ ids: [UUID], run: () async throws -> Void) async throws {
        do {
            try await run()
        } catch {
            let remaining = await WKWebsiteDataStore.allDataStoreIdentifiers
            for id in ids where remaining.contains(id) {
                do {
                    try await WebKitStorage(identifier: id)?.remove()
                } catch {
                    Issue.record("Could not remove a synthetic test profile")
                }
            }
            throw error
        }
    }

    @Test func `Two ordinary spaces keep different logins and removal erases only one`() async throws {
        let a = UUID()
        let b = UUID()
        try await withCleanup([a, b]) {
            let first = SpacesModel(storage: try #require(WebKitStorage(identifier: a)))
            let other = SpacesModel(storage: try #require(WebKitStorage(identifier: b)))
            do {
                let login = try cookie()
                let jar = try data(first)
                #expect(jar.isPersistent)
                #expect(jar.identifier == a)
                await jar.httpCookieStore.setCookies([login])
                let sibling = try data(first)
                #expect(await sibling.httpCookieStore.allCookies().contains { $0.name == login.name })
                let separate = try data(other)
                #expect(separate.identifier == b)
                #expect(await separate.httpCookieStore.allCookies().isEmpty)
                await separate.httpCookieStore.setCookies([login])
                #expect(await separate.httpCookieStore.allCookies().count == 1)
                #expect(await jar.dataRecords(ofTypes: [WKWebsiteDataTypeCookies]).isEmpty == false)
            }
            try await first.remove()
            let identifiers = await WKWebsiteDataStore.allDataStoreIdentifiers
            #expect(!identifiers.contains(a))
            #expect(identifiers.contains(b))
            let replacement = SpacesModel(storage: try #require(WebKitStorage(identifier: a)))
            #expect(try await data(replacement).httpCookieStore.allCookies().isEmpty)
            #expect(try await data(other).httpCookieStore.allCookies().count == 1)
            try await replacement.remove()
            try await other.remove()
        }
    }

    @Test func `Site and space clearing have different scopes after reopening`() async throws {
        let a = UUID()
        let b = UUID()
        try await withCleanup([a, b]) {
            let first = try #require(WebKitStorage(identifier: a))
            let neighbor = try #require(WebKitStorage(identifier: b))
            do {
                let jar = try data(SpacesModel(storage: first))
                let other = try data(SpacesModel(storage: neighbor))
                let second = try #require(
                    HTTPCookie(properties: [
                        .domain: "example.org", .path: "/", .name: "second", .value: "kept",
                        .expires: Date(timeIntervalSinceNow: 3600), .secure: "TRUE",
                    ]))
                await jar.httpCookieStore.setCookies([try cookie(), second])
                await other.httpCookieStore.setCookies([try cookie()])
                let address = try #require(AddressInput.destination("www.example.com"))
                let group = try #require(await first.removal(for: address))
                try await group.remove()
                #expect(await jar.httpCookieStore.allCookies().map(\.name) == ["second"])
                try await first.clearBrowsingData()
                let reopened = try #require(WebKitStorage(identifier: a))
                #expect(try await data(SpacesModel(storage: reopened)).httpCookieStore.allCookies().isEmpty)
                #expect(await other.httpCookieStore.allCookies().count == 1)
            }
            try await first.remove()
            try await neighbor.remove()
        }
    }

    @Test func `Forgetting a site ends every choice made for it and no other`() throws {
        let storage = WebKitStorage(preview: UUID())
        let site = "birds.example"
        let other = "tides.example"
        let lowered = DocumentProtection(extraTracking: false, fingerprinting: false)
        for name in [site, other] {
            storage.links.toggle(name)
            storage.zoom.set(150, for: name)
            #if !PLUME_STORE
                storage.colors.set(name, adapt: false)
            #endif
            storage.protection.set(name, to: lowered)
            #if os(macOS)
                storage.work?.allow(.account, on: name)
            #endif
        }
        #if !PLUME_STORE
            #expect(!storage.links.cleans(site) && !storage.colors.adapts(site))
        #else
            #expect(!storage.links.cleans(site))
        #endif
        #expect(storage.protection.rules(site) == lowered)
        #expect(storage.forgetChoices(for: site))
        #if !PLUME_STORE
            #expect(storage.links.cleans(site) && storage.colors.adapts(site))
            #expect(!storage.links.cleans(other) && !storage.colors.adapts(other))
        #else
            #expect(storage.links.cleans(site) && !storage.links.cleans(other))
        #endif
        #expect(storage.protection.rules(site) == DocumentProtection() && storage.protection.rules(other) == lowered)
        #if os(macOS)
            #expect(storage.work?.knows(site) != true)
        #endif
        #expect(storage.zoom.percent(for: site) == 100 && storage.zoom.percent(for: other) == 150)
        // Forgetting twice changes nothing.
        #expect(storage.forgetChoices(for: site) && storage.links.cleans(site))
    }

    @Test func `Private cookies stay in memory and disappear with the window`() async throws {
        let window = SpacesModel(storage: WebKitStorage())
        weak var released: WKWebsiteDataStore?
        do {
            let store = try data(window)
            released = store
            #expect(!store.isPersistent)
            #expect(store.identifier == nil)
            await store.httpCookieStore.setCookies([try cookie()])
            #expect(try await data(window).httpCookieStore.allCookies().count == 1)
            let separate = SpacesModel(storage: WebKitStorage())
            #expect(try await data(separate).httpCookieStore.allCookies().isEmpty)
        }
        try await window.remove()
        let deadline = ContinuousClock.now + .seconds(5)
        while released != nil && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(released == nil)
        let next = SpacesModel(storage: WebKitStorage())
        #expect(try await data(next).httpCookieStore.allCookies().isEmpty)
    }

    @Test func `Live views prevent deletion and stale engines cannot reopen removed data`() async throws {
        let store = WebKitStorage()
        let engine = store.page(restoring: PageRestoration(address: nil))
        weak var reference: WKWebView?
        do {
            let view = try #require(engine.open { _ in } as? WKWebView)
            reference = view
            engine.close()
            await #expect(throws: WebKitStorage.Failure.inUse) { try await store.remove() }
            #expect(reference === view)
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while reference != nil && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try await store.remove()
        var failed = false
        let placeholder = engine.open { failed = !$0 }
        #expect(!(placeholder is WKWebView))
        #expect(engine.open { _ in } === placeholder)
        let failureDeadline = ContinuousClock.now + .seconds(5)
        while !failed && .now < failureDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(failed)
        engine.close()
    }
}
