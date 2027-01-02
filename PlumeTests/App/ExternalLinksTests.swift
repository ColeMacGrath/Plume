import AuthenticationServices
import Foundation
import Testing
import WebKit
@testable import Plume

/// Checks outside link handling without registering a scheme or using a real account.
@MainActor struct ExternalLinksTests {
    @Test func `Handoff accepts only checked web activities in the receiving window`() throws {
        let links = IncomingLinks()
        let other = IncomingLinks()
        let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
        links.continueBrowsing(activity)
        #expect(links.rejected && links.pending.isEmpty)
        let unrelated = NSUserActivity(activityType: "example.unrelated")
        unrelated.webpageURL = URL(string: "https://example.com/")
        links.continueBrowsing(unrelated)
        #expect(links.pending.isEmpty)
        activity.webpageURL = URL(string: "https://user@example.com/")
        links.continueBrowsing(activity)
        #expect(links.pending.isEmpty)
        links.rejected = false
        activity.webpageURL = URL(string: "https://example.com/guide?utm_source=sample")
        links.continueBrowsing(activity)
        guard case .web(let page) = links.pending.first else { Issue.record("Missing webpage"); return }
        #expect(page.url.absoluteString == "https://example.com/guide")
        #expect(!links.rejected && other.pending.isEmpty)
        for _ in 0..<16 { links.continueBrowsing(activity) }
        #expect(links.pending.count == 16 && links.rejected)
    }

    #if os(macOS)
        /// A window with a call keeps it, and another window of the space opens the link.
        @Test func `A link for another space waits for a window that can show it`() async throws {
            let root = WindowSessions(key: nil, store: FakeTabStore()), directory = root.directory
            await directory.load()
            let kept = directory.listings
            let studio = SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1, tint: .iris))
            try #require(await directory.save(kept + [studio], removing: nil))
            let calling = UUID(), other = UUID()
            directory.open(calling)
            func link(_ site: String) throws -> IncomingLinks.Destination {
                .web(try #require(AddressInput.destination(site)))
            }
            #expect(directory.handOver(try link("birds.example"), to: UUID(), from: calling) == nil)
            #expect(directory.spaceAwaitingWindow == nil && directory.handedLinks.isEmpty)
            // Without a window of that space, a new one opens there.
            #expect(directory.handOver(try link("birds.example"), to: studio.id, from: calling) == false)
            #expect(directory.spaceAwaitingWindow == studio.id)
            try #require(directory.select(studio.id, in: other) != nil)
            #expect(directory.spaceAwaitingWindow == nil)
            #expect(directory.handOver(try link("nests.example"), to: studio.id, from: calling) == true)
            #expect(directory.takeLinks(for: directory.initial, in: calling).isEmpty)
            #expect(directory.takeLinks(for: studio.id, in: other).count == 2)
            #expect(directory.takeLinks(for: studio.id, in: other).isEmpty)
            for _ in 0..<16 {
                #expect(directory.handOver(try link("birds.example"), to: studio.id, from: calling) == true)
            }
            #expect(directory.handOver(try link("birds.example"), to: studio.id, from: calling) == nil)
            // Links never outlive their space.
            directory.close(other)
            try #require(await directory.save(kept, removing: studio.id))
            #expect(directory.handedLinks.isEmpty)
        }
    #endif

    #if os(macOS)
        @Test func `Only an incoming app authorization binds its exact callback and state`() throws {
            let initial = try #require(
                URL(
                    string:
                        "https://auth.example/authorize?response_type=code&redirect_uri=sample-app%3A%2F%2Fauth%2Fcallback&state=sample_state_12345"
                ))
            let address = try #require(WebAddress(initial))
            let now = ContinuousClock.now
            let transaction = try #require(ExternalAppCallback(address, now: now))
            let result = try #require(URL(string: "sample-app://auth/callback?code=sample&state=sample_state_12345"))
            #expect(transaction.matches(result, source: "auth.example", now: now))
            #expect(transaction.authorizes(address, now: now))
            #expect(!transaction.authorizes(address, now: now + .seconds(601)))
            for text in [
                initial.absoluteString.replacingOccurrences(of: "auth.example", with: "another.example"),
                initial.absoluteString.replacingOccurrences(of: "sample_state_12345", with: "another_state_12345"),
                initial.absoluteString.replacingOccurrences(of: "sample-app", with: "different-app"),
            ] {
                let changed = try #require(URL(string: text).flatMap(WebAddress.init))
                #expect(!transaction.authorizes(changed, now: now))
            }
            #expect(!transaction.matches(result, source: "other.example", now: now))
            let defaultPort = try #require(
                URL(string: initial.absoluteString.replacingOccurrences(of: "auth.example/", with: "auth.example:443/"))
            )
            let normalized = try #require(WebAddress(defaultPort).flatMap { ExternalAppCallback($0, now: now) })
            #expect(normalized.matches(result, source: "auth.example", now: now))
            #expect(!normalized.matches(result, source: "auth.example:444", now: now))
            #expect(!transaction.matches(result, source: "auth.example", now: now + .seconds(601)))
            for url in [
                "sample-app://auth/callback?code=sample&state=other",
                "sample-app://auth/callback?code=sample&state=sample_state_12345&command=run",
                "sample-app://auth/callback?code=sample&code=another&state=sample_state_12345",
                "sample-app://auth/other?code=sample&state=sample_state_12345",
                "sample-app://user:password@auth/callback?code=sample&state=sample_state_12345",
                "sample-app://auth/callback?code=sample&state=sample_state_12345#fragment",
                "sample-app://auth/callback?code=%00&state=sample_state_12345",
            ] {
                #expect(!transaction.matches(try #require(URL(string: url)), source: "auth.example", now: now))
            }
            let links = IncomingLinks()
            links.receive(initial)
            guard case .authorization(let checked, let callback) = links.pending.first else {
                Issue.record("Missing authorization transaction")
                return
            }
            #expect(checked.url == initial && callback.matches(result, source: "auth.example"))
            let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            activity.webpageURL = initial
            links.continueBrowsing(activity)
            guard case .web = links.pending.last else { Issue.record("Handoff must only open the website"); return }
        }
    #endif

    #if os(macOS)
        @Test(arguments: [
            "file:///callback", "x-apple.systempreferences://callback", "sample-app://auth/command",
            "sample-app:/oauth2redirect/provider", "http://127.0.0.1:49152/callback",
            "sample-app://auth/../callback", "sample-app://user:secret@auth/callback",
            "sample-app://auth/callback?command=launch", "sample-app://auth/callback#sample",
            "sample-app://auth/%63allback", "sample-app://auth:123/callback", "sample-app://auth//callback",
        ])
        func `Unsafe redirect endpoints cannot establish an authorization transaction`(redirect: String) throws {
            var initial = URLComponents()
            initial.scheme = "https"
            initial.host = "auth.example"
            initial.path = "/authorize"
            initial.queryItems = [
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "redirect_uri", value: redirect),
                URLQueryItem(name: "state", value: "sample_state_12345"),
            ]
            let address = try #require(initial.url.flatMap(WebAddress.init))
            #expect(ExternalAppCallback(address) == nil)
        }
    #endif

    #if os(macOS)
        @Test func `An authorization routed to another ordinary space attaches only to its new matching tab`()
            async throws
        {
            let source = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
            var routes: [EngineKind?] = []
            let target = TabsModel(store: FakeTabStore(), usesStartPage: true) { request in
                routes.append(request.engine)
                return FakeTabPage()
            }
            let secret = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
            defer { source.shutdown(); target.shutdown(); secret.shutdown() }
            await source.restore(UUID())
            await target.restore(UUID())
            await secret.restore(UUID())
            let original = try #require(source.selected?.id)
            let blank = try #require(target.selected?.id)
            let url = try #require(
                URL(
                    string:
                        "https://auth.example/authorize?response_type=code&redirect_uri=sample-app%3A%2F%2Fauth%2Fcallback&state=sample_state_12345"
                ))
            let links = IncomingLinks()
            links.receive(url)
            guard case .authorization(let site, let callback) = links.pending.first else {
                Issue.record("Missing authorization transaction")
                return
            }
            #expect(!ExternalLinks.openTab(site, in: secret, authorization: callback, newTab: true))
            #expect(ExternalLinks.openTab(site, in: target, authorization: callback, newTab: true))
            #expect(target.selected?.id != blank && target.session.tabs.count == 2)
            #expect(target.current?.navigation.externalCallback?.authority == "auth.example")
            #expect(source.selected?.id == original && source.current == nil)
            let authorized = try #require(target.selected?.id)
            target.current?.navigation.location = .web(site, secure: true)
            let other = try #require(AddressInput.destination("another.example/"))
            #expect(ExternalLinks.openTab(other, in: target, authorization: callback, newTab: true))
            #expect(target.current?.navigation.externalCallback == nil)
            #expect(routes == [.webKit, nil])
            target.select(authorized)
            #expect(target.current?.navigation.externalCallback?.authority == "auth.example")
        }
    #endif

    #if os(macOS)
        @Test func `A sign-in for a local port attaches only to its new tab and never comes from Handoff`() async throws
        {
            let url = try #require(
                URL(
                    string: "https://auth.example/authorize?response_type=code&state=sample_state_12345"
                        + "&redirect_uri=http%3A%2F%2Flocalhost%3A54545%2Fcallback"))
            let links = IncomingLinks()
            links.receive(url)
            guard case .loopback(let site, let waiting) = links.pending.first else {
                Issue.record("Missing local sign-in")
                return
            }
            #expect(site.url == url && waiting.site == "localhost:54545")
            let activity = NSUserActivity(activityType: NSUserActivityTypeBrowsingWeb)
            activity.webpageURL = url
            links.continueBrowsing(activity)
            guard case .web = links.pending.last else { Issue.record("Handoff must only open the website"); return }

            let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
            let secret = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
            defer { tabs.shutdown(); secret.shutdown() }
            await tabs.restore(UUID())
            await secret.restore(UUID())
            #expect(!ExternalLinks.openTab(site, in: secret, loopback: waiting, newTab: true))
            #expect(ExternalLinks.openTab(site, in: tabs, loopback: waiting, newTab: true))
            #expect(tabs.current?.navigation.loopback?.site == "localhost:54545")
            tabs.current?.navigation.location = .web(site, secure: true)
            let other = try #require(AddressInput.destination("another.example/"))
            #expect(ExternalLinks.openTab(other, in: tabs, newTab: true))
            #expect(tabs.current?.navigation.loopback == nil)
        }
    #endif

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

    @Test func `Hiding a local file ends its review and a later question has a new identity`() throws {
        let file = try #require(LocalHTML(URL(filePath: "/tmp/Example.html")))
        let page = LocalHTMLPage(file: file) { _ in }
        defer { page.close() }
        page.reviewing = true
        let first = try #require(page.reviewID)
        page.reviewing = true
        #expect(page.reviewID == first)
        page.hide()
        #expect(!page.reviewing && page.reviewID == nil)
        page.reviewing = true
        #expect(page.reviewID != nil && page.reviewID != first && page.rights == HTMLRights())
    }

    @Test func localFilesAreWindowOnlyTabs() async throws {
        let window = UUID()
        let store = FakeTabStore()
        let tabs = TabsModel(store: store, usesStartPage: true) { _ in FakeTabPage() }
        let secret = TabsModel(store: nil, usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown(); secret.shutdown() }
        let url = URL(filePath: "/tmp/Example.htm")
        let file = try #require(LocalHTML(url))
        let links = IncomingLinks()
        links.receive(url)
        guard case .file(let queued) = links.pending.first else {
            Issue.record("File did not queue during launch")
            return
        }
        #expect(!tabs.openFile(file, open: links.receive))
        await secret.restore(UUID())
        #expect(!secret.openFile(file, open: links.receive))
        await tabs.restore(window)
        let original = tabs.session
        try #require(tabs.openFile(queued, open: links.receive))
        let first = try #require(tabs.selected)
        let page = try #require(tabs.localPage)
        #expect(first.localFile && first.address == nil && tabs.current == nil)
        #expect(tabs.decoration(for: first.id).title == "Example.htm")
        tabs.togglePin(first.id)
        #expect(!tabs.move(first.id, before: nil, pinned: true))
        #expect(tabs.pinCount == 0 && !tabs.canStartGroup)
        try #require(tabs.openFile(file, open: links.receive))
        #expect(tabs.localPage !== page && tabs.session.tabs.count == 3)
        tabs.select(first.id)
        #expect(tabs.localPage === page)
        await tabs.flush()
        let saved = try await store.load(window)
        #expect(saved?.tabs.map(\.id) == original.tabs.map(\.id))
        #expect(saved?.selection == original.selection)
        let link = try #require(AddressInput.destination("birds.example"))
        #expect(!tabs.visitFromStart(link))
        #expect(ExternalLinks.openTab(link, in: tabs))
        #expect(tabs.session.tabs.count == 4 && tabs.current != nil)
        tabs.select(first.id)
        #expect(tabs.closeForShortcut())
        #expect(!tabs.canReopen && !tabs.session.tabs.contains(where: { $0.id == first.id }))
    }

    /// A link in a downloaded file must not act for another app, even if it looks like that app’s sign-in.
    @Test func `A link in a local file opens as an ordinary tab`() async throws {
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { _ in FakeTabPage() }
        defer { tabs.shutdown() }
        await tabs.restore(UUID())
        let links = IncomingLinks()
        let url = try #require(
            URL(
                string: "https://login.example/authorize?response_type=code&client_id=app&state=abcdefgh12345678"
                    + "&redirect_uri=sample-app%3A%2F%2Fdone&code_challenge=abc&code_challenge_method=S256"))
        let count = tabs.session.tabs.count
        let follow = ExternalLinks.follow(in: tabs, links)
        follow(url)
        #expect(links.pending.isEmpty && !links.rejected)
        #expect(tabs.session.tabs.count == count + 1)
        #expect(tabs.current?.navigation.externalCallback == nil)
        follow(try #require(URL(string: "file:///tmp/other.html")))
        #expect(links.rejected && links.pending.isEmpty && tabs.session.tabs.count == count + 1)
    }

    /// A document that shows itself inside a frame would otherwise repeat.
    @Test func `A local file never opens inside itself`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "page.html")
        try Data(
            """
            <title>ready</title><iframe src="page.html"></iframe><script>
            if (parent !== window) parent.postMessage('inside', '*');
            addEventListener('message', event => { document.title = event.data; });
            setTimeout(() => { if (document.title === 'ready') document.title = 'alone'; }, 800);
            </script>
            """.utf8
        ).write(to: url)
        let page = LocalHTMLPage(file: try #require(LocalHTML(url))) { _ in }
        defer { page.close() }
        page.display()
        page.reviewing = true
        await page.approve(HTMLRights(scripts: true), remember: false, project: false)
        for _ in 0..<200 {
            if let title = (page.content as? WKWebView)?.title, title != "ready", !title.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect((page.content as? WKWebView)?.title == "alone")
    }

    /// Calls and WebTransport reach other computers past the proxy and the offline rules.
    ///
    /// They must be gone in every frame.
    @Test func `An allowed script in a local file has no way around the network rules`() async throws {
        let title = try await localTitle(
            """
            <title>ready</title><body><script>
            const names = ['RTCPeerConnection', 'webkitRTCPeerConnection'];
            const look = w => names.filter(name => { try { return w[name] !== undefined } catch { return false } });
            const found = look(window);
            const blank = document.createElement('iframe');
            document.body.append(blank);
            found.push(...look(blank.contentWindow));
            (async () => {
                const tries = [
                    fetch('https://birds.example/').then(() => 'fetch', () => ''),
                    fetch(new URL('other.txt', location)).then(() => 'file', () => ''),
                    new Promise(done => {
                        try {
                            const socket = new WebSocket('wss://birds.example/');
                            socket.onopen = () => done('socket');
                            socket.onerror = socket.onclose = () => done('');
                        } catch { done('') }
                    }),
                ];
                found.push(...(await Promise.all(tries)).filter(Boolean));
                document.title = found.length ? found.join(' ') : 'closed';
            })();
            </script>
            """, rights: HTMLRights(scripts: true))
        #expect(title == "closed")
    }

    @Test func `Scripts in a local file wait for permission`() async throws {
        let page = "<title>ready</title><script>document.title = 'ran'</script>"
        let waiting = try await localTitle(page, rights: nil, wait: 40)
        #expect(waiting == "ready")
        // Internet access alone never runs them either.
        let online = try await localTitle(page, rights: HTMLRights(network: true), wait: 40)
        #expect(online == "ready")
        #expect(try await localTitle(page, rights: HTMLRights(scripts: true)) == "ran")
    }

    /// Opens a file with these rights and returns its title once a script changed it.
    ///
    /// - Parameters:
    ///   - document: The HTML. Its title starts as “ready”.
    ///   - rights: What a person approves, or nil to leave the question unanswered.
    ///   - wait: How many times to look once the page has a title, 25 milliseconds apart.
    /// - Returns: The title, or nil if the file didn’t open.
    /// - Throws: A file error, or a failed requirement of the test.
    private func localTitle(_ document: String, rights: HTMLRights?, wait: Int = 400) async throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "page.html")
        try Data(document.utf8).write(to: url)
        try Data("private".utf8).write(to: folder.appending(path: "other.txt"))
        // Without a route of its own, a file with internet access stays closed.
        let route = rights?.network == true ? WebKitProxyBridge(controller: ProxyController(), spaceID: UUID()) : nil
        let page = LocalHTMLPage(file: try #require(LocalHTML(url)), proxy: route) { _ in }
        defer { page.close() }
        page.display()
        if let rights {
            page.reviewing = true
            await page.approve(rights, remember: false, project: false)
        }
        // Starting the process of a page can take most of a second, which says nothing about its scripts.
        try await settle { (page.content as? WKWebView)?.title?.isEmpty == false }
        for _ in 0..<wait {
            if let title = (page.content as? WKWebView)?.title, title != "ready", !title.isEmpty { return title }
            try await Task.sleep(for: .milliseconds(25))
        }
        return (page.content as? WKWebView)?.title
    }

    #if os(iOS)
        /// Only the Mac has a list where a remembered file can be forgotten.
        @Test func `On iPhone and iPad a file may use the internet, but only once`() async throws {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".html")
            try Data("<title>ready</title>".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let bridge = WebKitProxyBridge(controller: ProxyController(), spaceID: UUID())
            bridge.htmlPermissions = HTMLPermissions(space: UUID(), storage: nil)
            let page = LocalHTMLPage(file: try #require(LocalHTML(url)), proxy: bridge) { _ in }
            defer { page.close() }
            page.display()
            #expect(page.permissions == nil)
            page.reviewing = true
            await page.approve(HTMLRights(network: true), remember: true, project: false)
            for _ in 0..<800 where page.content == nil && !page.failed { try await Task.sleep(for: .milliseconds(25)) }
            #expect(page.content != nil && !page.failed && page.rights.network)
            #expect(page.grantID == nil && bridge.htmlPermissions?.entries.isEmpty == true)
        }
    #endif

    /// Keeps file grants in memory and fails on request.
    private final class FakeGrants: HTMLGrantStore {
        private(set) var saved: [HTMLGrant]
        var failsRead = false
        var failsWrite = false

        init(_ saved: [HTMLGrant]) { self.saved = saved }

        func fail(read: Bool, write: Bool) { (failsRead, failsWrite) = (read, write) }

        func htmlGrants(_ space: UUID) throws -> [HTMLGrant] {
            guard !failsRead else { throw LocalStorage.Failure.invalid }
            return saved
        }

        func saveHTMLGrants(_ grants: [HTMLGrant], in space: UUID) throws {
            guard !failsWrite else { throw LocalStorage.Failure.invalid }
            saved = grants
        }
    }

    @Test func `A file permission that can’t be read or removed is never lost or used again`() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory
        ).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = UUID().uuidString, space = UUID()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func grant(_ file: String, _ rights: HTMLRights) throws -> HTMLGrant {
            let url = folder.appending(path: file)
            try Data("<p>Example</p>".utf8).write(to: url)
            return try HTMLGrant(file: try #require(LocalHTML(url)), folder: nil, project: false, rights: rights)
        }
        let first = try grant("first.html", HTMLRights(scripts: true))
        let second = try grant("second.html", HTMLRights(network: true))
        let third = try grant("third.html", HTMLRights(scripts: true))
        let store = FakeGrants([first, second])
        store.fail(read: true, write: false)
        let model = HTMLPermissions(space: space, storage: store, defaults: defaults)
        await model.load()
        #expect(model.trouble == .unread && model.usable.isEmpty)
        // Nothing replaces a list that nobody could read.
        await model.change(third)
        #expect(store.saved.map(\.id) == [first.id, second.id])
        #expect(!model.usable.contains { $0.id == third.id })

        store.fail(read: false, write: true)
        await model.load()
        #expect(model.trouble == nil && model.usable.map(\.id) == [first.id, second.id])
        await model.change(first, remove: true)
        #expect(model.trouble == .unremoved && model.isRefused(first) && !model.isRefused(second))
        #expect(model.usable.map(\.id) == [second.id] && model.entries.count == 2)
        // The next launch still knows about the removal.
        let next = HTMLPermissions(space: space, storage: store, defaults: defaults)
        await next.load()
        #expect(next.trouble == .unremoved && next.usable.map(\.id) == [second.id])
        store.fail(read: false, write: false)
        await next.change(first, remove: true)
        #expect(next.trouble == nil && next.entries.map(\.id) == [second.id])
        #expect(store.saved.map(\.id) == [second.id])
        #expect(defaults.object(forKey: HTMLPermissions.refusedKey(space)) == nil)
    }

    #if os(macOS)
        @Test func `Removing a file permission closes its rights even when storage fails`() async throws {
            let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appending(path: UUID().uuidString + ".html")
            try Data("<title>ready</title>".utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let name = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let store = FakeGrants([])
            let bridge = WebKitProxyBridge(controller: ProxyController(), spaceID: UUID())
            let model = HTMLPermissions(space: UUID(), storage: store, defaults: defaults)
            bridge.htmlPermissions = model
            let page = LocalHTMLPage(file: try #require(LocalHTML(url)), proxy: bridge) { _ in }
            defer { page.close() }
            page.display()
            for _ in 0..<400 where page.content == nil { try await Task.sleep(for: .milliseconds(25)) }
            page.reviewing = true
            await page.approve(HTMLRights(scripts: true), remember: true, project: false)
            let grant = try #require(model.usable.first)
            #expect(page.grantID == grant.id && page.rights.scripts)
            store.fail(read: false, write: true)
            await model.change(grant, remove: true)
            #expect(page.grantID == nil && page.rights == HTMLRights() && model.trouble == .unremoved)
        }
    #endif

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
        let nested = folder.appending(path: "src", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let child = nested.appending(path: "index.html")
        try "<p>Project</p>".write(to: child, atomically: true, encoding: .utf8)
        let project = try #require(LocalHTML(child))
        #expect(await project.scope(folder: folder) == folder)
        #expect(await file.scope(folder: nested) == nil)
        #expect(await file.scope(folder: URL(filePath: "/")) == nil)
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
        "plume:play",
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

    #if os(macOS)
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
    #endif
}
