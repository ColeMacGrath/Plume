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
            URL(string: initial.absoluteString.replacingOccurrences(of: "auth.example/", with: "auth.example:443/")))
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

    @Test func `An authorization routed to another ordinary space attaches only to its new matching tab`() async throws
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

    @Test func `A sign-in for a local port attaches only to its new tab and never comes from Handoff`() async throws {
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
