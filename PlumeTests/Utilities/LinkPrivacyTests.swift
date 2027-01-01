import Foundation
import Testing
import WebKit

@testable import Plume

/// Exercises privacy defaults and preservation of the original destination.
@MainActor struct LinkPrivacyTests {
    @Test func temporarySessionRequiresTheSameLiveSpace() throws {
        let visit = try #require(AddressInput.destination("http://10.5.4.3:8080/")?.upgrade)
        var handoff = PageRestoration(address: WebAddress(visit.plain), httpVisit: visit, engine: .webKit)
        var owner: WebKitStorage? = WebKitStorage()
        let session = try #require(WebKitPage(storage: owner, restoration: handoff).status.localSession)
        handoff.localSession = session
        #expect(WebKitPage(storage: owner, restoration: handoff).status.localSession === session)
        #expect(WebKitPage(storage: WebKitStorage(), restoration: handoff).status.localSession !== session)
        owner = nil
        #expect(WebKitPage(restoration: handoff).status.localSession !== session)
    }

    @Test func confirmedLocalSessionSurvivesPortChange() async throws {
        let first = try #require(AddressInput.destination("http://172.20.2.3:8080/")?.upgrade)
        let second = try #require(AddressInput.destination("http://172.20.2.3:9001/")?.upgrade)
        let storage = WebKitStorage()
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { restoration in
            let engine = WebKitPage(storage: storage, restoration: restoration, simulated: "<title>Local</title>")
            engine.status.scripts = ScriptPolicy()
            return BrowserModel(engine: engine, restoration: restoration)
        }
        await tabs.restore(UUID(), fresh: true)
        let input = try #require(AddressInput.destination("http://172.20.2.3:8080/"))
        try #require(tabs.visitFromStart(input))
        func confirm(_ visit: HTTPDestination) async throws -> WKWebView {
            let source = try #require(tabs.current?.navigation)
            try #require(source.currentHTTPVisit == visit)
            source.replacePage?(PageRestoration(address: WebAddress(visit.plain), httpVisit: visit, engine: .webKit))
            let model = try #require(tabs.current as? BrowserModel)
            let view = try #require(model.open() as? WKWebView)
            let deadline = ContinuousClock.now + .seconds(8)
            while model.phase == .loading && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(model.phase == .ready)
            return view
        }
        let firstView = try await confirm(first)
        let cookie = try #require(
            HTTPCookie(properties: [
                .name: "fixture", .value: "local", .domain: "172.20.2.3", .path: "/",
            ]))
        await firstView.configuration.websiteDataStore.httpCookieStore.setCookies([cookie])
        #expect(!first.initialRequest(continuing: false).httpShouldHandleCookies)
        #expect(second.initialRequest(continuing: true).httpShouldHandleCookies)
        let model = try #require(tabs.current as? BrowserModel)
        try #require(model.submit(second.plain.absoluteString))
        let replace = try #require(model.navigation.replacePage)
        let request = PageRestoration(address: WebAddress(second.plain), httpVisit: second, engine: .webKit)
        var injected = request
        let originalSession = try #require(model.navigation.localSession)
        injected.localSession = originalSession
        replace(injected)
        replace(PageRestoration(address: WebAddress(first.plain), httpVisit: second, engine: .webKit))
        #if !PLUME_STORE
            replace(PageRestoration(address: WebAddress(second.plain), httpVisit: second, engine: .chromium))
        #endif
        try #require(tabs.current?.navigation === model.navigation)
        let next = try await confirm(second)
        let active = try #require(tabs.current?.navigation)
        replace(request)
        #expect(tabs.current?.navigation === active)
        #expect(firstView !== next)
        #expect(firstView.configuration.websiteDataStore === next.configuration.websiteDataStore)
        #expect(!next.configuration.websiteDataStore.isPersistent)
        #expect(
            await next.configuration.websiteDataStore.httpCookieStore.allCookies().contains { $0.name == "fixture" })
        let other = try #require(AddressInput.destination("http://172.20.2.4:8080/")?.upgrade)
        let current = try #require(tabs.current as? BrowserModel)
        try #require(current.submit(other.plain.absoluteString))
        let separate = try await confirm(other)
        #expect(separate.configuration.websiteDataStore !== next.configuration.websiteDataStore)
        #expect(await separate.configuration.websiteDataStore.httpCookieStore.allCookies().isEmpty)
        tabs.current?.close()
        tabs.add()
        try #require(tabs.visitFromStart(input))
        let fresh = try await confirm(first)
        #expect(fresh.configuration.websiteDataStore !== firstView.configuration.websiteDataStore)
        #expect(await fresh.configuration.websiteDataStore.httpCookieStore.allCookies().isEmpty)
        tabs.current?.close()
    }

    @Test func routerReviewRequiresAnExactTypedRoot() throws {
        let page = PageNavigation()
        page.replacePage = { _ in Issue.record("Review must not navigate") }
        let root = try #require(URL(string: "https://10.0.0.1/"))
        #expect(WebAddress.submitted(root)?.routerReview == nil)
        #expect(WebAddress(root)?.routerReview == nil)
        for text in ["10.0.0.1", "https://10.0.0.1/"] {
            let review = try #require(AddressInput.destination(text)?.routerReview)
            page.failure = .certificate
            page.offerRouterReview(review, failed: URL(string: "https://10.0.0.2/"))
            #expect(page.routerReview == nil)
            page.passive = true
            page.offerRouterReview(review, failed: root)
            #expect(page.routerReview == nil)
            page.passive = false
            page.offerRouterReview(review, failed: root)
            #expect(page.routerReview == review)
            #expect(page.httpOffer == nil)
            // The button of an earlier look at the page works only while that page still waits.
            let ask = try #require(page.askAgainAboutHTTP)
            page.finishAuthentication = { _ in true }
            ask()
            #expect(page.httpOffer == nil)
            page.finishAuthentication = nil
            ask()
            #expect(page.currentHTTPVisit == review)
            page.failure = .proxyBlocked
            #expect(page.currentHTTPVisit == nil && page.routerReview == nil)
            #expect(page.askAgainAboutHTTP == nil)
            page.httpOffer = nil
            ask()
            #expect(page.httpOffer == nil)
        }
        // No server receives a fragment, so the review leaves it out.
        let fragment = try #require(AddressInput.destination("10.0.0.1#secret")?.routerReview)
        #expect(fragment.plain.fragment() == nil && fragment.secure.fragment() == nil)
        #expect(HTTPDestination.same(fragment.secure, root))
        for text in [
            "https://birds.example/", "https://10.0.0.1:8443/", "10.0.0.1/token", "10.0.0.1?utm_source=one",
            "127.0.0.1", "172.32.0.1", "http://10.0.0.1", "https://10.0.0.01/",
        ] {
            #expect(AddressInput.destination(text)?.routerReview == nil)
        }
    }

    @Test(arguments: [PageFailure.certificate, .unreachable])
    func `A saved exception opens a bare private address without asking`(failure: PageFailure) async throws {
        let review = try #require(AddressInput.destination("10.0.0.1")?.routerReview)
        for saved in ["10.0.0.1:80", "10.0.0.1:8080", "10.0.0.2:80"] {
            var visits: [PageRestoration] = []
            let page = PageNavigation()
            page.replacePage = { visits.append($0) }
            page.httpExceptions = HTTPExceptions(read: { [saved] })
            page.failure = failure
            await page.openSavedHTTPVisit()
            #expect(visits.isEmpty)
            page.offerRouterReview(review, failed: review.secure)
            page.passive = true
            await page.openSavedHTTPVisit()
            #expect(visits.isEmpty)
            page.passive = false
            await page.openSavedHTTPVisit()
            #expect(visits.map(\.httpVisit) == (saved == review.site ? [review] : []))
        }
        // Private windows have no list, so they always ask.
        let page = PageNavigation()
        page.replacePage = { _ in Issue.record("A private window must ask first") }
        page.failure = failure
        page.offerRouterReview(review, failed: review.secure)
        await page.openSavedHTTPVisit()
        #expect(page.routerReview == review)
    }

    /// The real tab must accept the visit and open HTTP, or a saved exception changes nothing.
    @Test(arguments: [PageFailure.certificate, .unreachable])
    func `A tab opens a private address that has a saved exception`(failure: PageFailure) async throws {
        let address = try #require(AddressInput.destination("10.0.0.1"))
        let review = try #require(address.routerReview)
        for saved in [review.site, "10.0.0.1:8080"] {
            var opened: [PageRestoration] = []
            let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { restoration in
                opened.append(restoration)
                let engine = WebKitPage(restoration: restoration, simulated: "<title>Local</title>")
                engine.status.scripts = ScriptPolicy()
                engine.status.httpExceptions = HTTPExceptions(read: { [saved] })
                return BrowserModel(engine: engine, restoration: restoration)
            }
            await tabs.restore(UUID(), fresh: true)
            try #require(tabs.visitFromStart(address))
            let page = try #require(tabs.current?.navigation)
            defer { tabs.current?.close() }
            page.failure = failure
            page.offerRouterReview(review, failed: review.secure)
            await page.openSavedHTTPVisit()
            let next = try #require(tabs.current?.navigation)
            #expect((next !== page) == (saved == review.site))
            #expect(opened.last?.httpVisit == (saved == review.site ? review : nil))
        }
    }

    @Test func localServiceLinksRequireAnIndependentPortDecision() throws {
        let origin = try #require(AddressInput.destination("http://10.20.30.40/")?.upgrade)
        let destination = try #require(URL(string: "http://10.20.30.40:8081/panel"))
        var request = URLRequest(url: destination)
        #expect(!origin.allowsRouterNavigation(request))
        let candidate = try #require(origin.localLink(request))
        #expect(candidate.plain == destination && candidate.direct)
        #expect(candidate.site == "10.20.30.40:8081")
        for target in [
            "http://10.20.30.41:8081", "http://10.20.30.40.example", "http://user@10.20.30.40:8081",
            "https://10.20.30.40/", "http://10.20.30.40:8081/?token=example", "http://10.20.30.40:8081/#secret",
        ] {
            let url = try #require(URL(string: target))
            #expect(origin.localLink(URLRequest(url: url)) == nil)
        }
        request.setValue("sample", forHTTPHeaderField: "Authorization")
        #expect(origin.localLink(request) == nil)
        request = URLRequest(url: destination)
        request.setValue("sample", forHTTPHeaderField: "Proxy-Authorization")
        #expect(origin.localLink(request) == nil)
        request = URLRequest(url: destination)
        request.httpBodyStream = InputStream(data: Data([1]))
        #expect(origin.localLink(request) == nil)
        request = URLRequest(url: destination)
        request.setValue("sample", forHTTPHeaderField: "Cookie")
        request.setValue("sample", forHTTPHeaderField: "Referer")
        let fresh = try #require(origin.localLink(request)).initialRequest(continuing: true)
        #expect(fresh.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(fresh.value(forHTTPHeaderField: "Referer") == nil)
        request = URLRequest(url: destination)
        request.httpMethod = "POST"
        #expect(origin.localLink(request) == nil)
        let external = try #require(AddressInput.destination("http://birds.local")?.upgrade)
        #expect(external.localLink(URLRequest(url: destination)) == nil)
        #expect(!external.initialRequest(continuing: true).httpShouldHandleCookies)
    }

    @Test func localResourceRulesMatchOnlyTheApprovedEndpoint() async throws {
        let ordinary = try #require(AddressInput.destination("http://birds.local/")?.upgrade)
        #expect(StarterRules.routerSource(for: ordinary) == nil)
        for suffix in ["", ":8080"] {
            let host = "10.20.30.40" + suffix
            let visit = try #require(AddressInput.destination("http://" + host + "/")?.upgrade)
            let source = try #require(StarterRules.routerSource(for: visit))
            let rules = try JSONDecoder().decode([[String: [String: String]]].self, from: Data(source.utf8))
            try #require(rules.count == 3)
            #expect(rules[0]["action"]?["type"] == "block")
            #expect(rules[0]["trigger"]?["url-filter"] == ".*")
            for (index, scheme) in [(1, "http"), (2, "ws")] {
                #expect(rules[index]["action"]?["type"] == "ignore-previous-rules")
                let pattern = try #require(rules[index]["trigger"]?["url-filter"])
                let prefix = scheme + "://"
                #expect((prefix + host + "/status").range(of: pattern, options: .regularExpression) != nil)
                for target in [
                    prefix + "10.20.30.41" + suffix + "/", prefix + "10.20.30.40:8081/",
                    prefix + host + ".example/", prefix + host + "@birds.example/",
                    prefix + "10x20x30x40" + suffix + "/", "https://birds.example/" + prefix + host + "/",
                ] {
                    #expect(target.range(of: pattern, options: .regularExpression) == nil)
                }
            }
            #expect(await StarterRules.routerRules(for: visit) != nil)
        }
    }

    @Test func routerNavigationStaysWithTheApprovedDevice() throws {
        let visit = try #require(AddressInput.destination("http://10.0.0.1:8080")?.upgrade)
        let url = try #require(URL(string: "http://10.0.0.1:8080/dashboard?tab=home"))
        var request = URLRequest(url: url)
        #expect(!visit.matches(request))
        #expect(visit.allowsRouterNavigation(request))
        request.httpMethod = "POST"
        #expect(!visit.allowsRouterNavigation(request))
        request.httpMethod = "GET"
        request.setValue("sample", forHTTPHeaderField: "Authorization")
        #expect(!visit.allowsRouterNavigation(request))
        for other in [
            "http://10.0.0.1/", "http://10.0.0.2:8080/", "https://10.0.0.1:8080/",
            "http://10.0.0.1.example:8080/", "http://user@10.0.0.1:8080/", "file:///dashboard",
        ] {
            #expect(!visit.containsRouterURL(URL(string: other)))
        }
        let ordinary = try #require(AddressInput.destination("http://birds.local")?.upgrade)
        #expect(!ordinary.allowsRouterNavigation(URLRequest(url: ordinary.plain)))
    }

    @Test(arguments: [true, false])
    func isolatedRouterRespectsScriptBlocks(blocked: Bool) async throws {
        let visit = try #require(AddressInput.destination("http://10.0.0.1/")?.upgrade)
        let address = try #require(WebAddress(visit.plain))
        let example = """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'">
            <title>Static</title><script>document.title = 'Dashboard'</script>
            """
        let engine = WebKitPage(
            restoration: PageRestoration(address: address, httpVisit: visit, engine: .webKit), simulated: example)
        defer { engine.close() }
        engine.status.scripts = ScriptPolicy(read: { blocked ? ["10.0.0.1"] : [] })
        var result: Bool?
        let view = try #require(engine.open { result = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(8)
        while result == nil && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(result == true)
        let expected = blocked ? "Static" : "Dashboard"
        while view.title != expected && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(view.title == expected)
        #expect(engine.status.runningScripts == !blocked)
        #expect(engine.status.secureSite == nil)
        #expect(!view.configuration.websiteDataStore.isPersistent)
    }

    @Test func settingsAcceptOnlyExactHTTPAuthorities() async throws {
        for text in [
            "", "https://10.0.0.1", "*.example", "birds.example/a", "birds.example?token=one",
            "user@example.org", "birds.example#start", "10.0.0.01", "10.0.0.1:0", "10.0.0.1:65536",
            "10.0.0.1:080", "birds.example%2Fevil", "bird s", "birds.example\n", "//birds.example",
            "birds.example", "http://birds.example/", "birds.example:8080", "203.0.113.7", "127.example.com",
        ] {
            #expect(HTTPDestination.exception(text) == nil)
        }
        #expect(HTTPDestination.exception("  BIRDS.local ") == "birds.local:80")
        #expect(HTTPDestination.exception("http://[::1]:8080/") == "[::1]:8080")
        let site = try #require(HTTPDestination.exception("http://10.0.0.1/"))
        let offer = try #require(AddressInput.destination("http://10.0.0.1/panel")?.upgrade)
        #expect(offer.site == site)
        #expect(offer.direct)
        let list = HTTPExceptions()
        #expect(await list.change(site, allow: true))
        #expect(list.allows(offer.site))
        #expect(!list.allows("10.0.0.1:8080"))
        #expect(await list.change(site, allow: false))
        #expect(!list.allows(offer.site))
        let bare = try #require(AddressInput.destination("10.0.0.1")?.upgrade)
        #expect(!bare.direct)
        #expect(HTTPDestination.same(try #require(URL(string: "https://10.0.0.1/")), bare.secure))
        for other in ["http://10.0.0.1", "https://10.0.0.2/", "https://10.0.0.1:8080/", "https://10.0.0.1/a"] {
            let url = try #require(URL(string: other))
            #expect(!HTTPDestination.same(url, bare.secure))
        }
    }

    @Test(arguments: [
        ("?utm_source=a", ""),
        ("?keep=a+b&utm_campaign=x&keep=%2F#part", "?keep=a+b&keep=%2F#part"),
        ("?gclid=a&FbClId=b&x=%26%3D", "?x=%26%3D"),
        ("?utm_source=a&sig=1", "?utm_source=a&sig=1"),
        ("?utm_source=a&X-Amz-Signature=s", "?utm_source=a&X-Amz-Signature=s"),
        ("?utm_source=x&next=other", "?utm_source=x&next=other"),
        ("?utm_source=a&%73ig=1", "?utm_source=a&%73ig=1"),
        ("?foo=utm_source#?gclid=1", "?foo=utm_source#?gclid=1"),
        ("?utm_source=x&&key=value", "?utm_source=x&&key=value"),
    ])
    func `Only explicit tracking fields disappear and other bytes stay identical`(input: String, expected: String)
        throws
    {
        let base = "https://birds.example:8443/a%2Fb"
        let url = try #require(URL(string: base + input))
        let original = try #require(WebAddress(url))
        let result = LinkPrivacy.clean(original)
        #expect(result.url.absoluteString == base + expected)
        #expect(result.authority == original.authority)
        #expect(LinkPrivacy.clean(result) == result)
    }

    @Test func `An upgrade never grants permission to send a plaintext request`() throws {
        let insecure = try #require(URL(string: "http" + "://birds.example:80/path?q=1"))
        let encrypted = try #require(LinkPrivacy.upgrade(insecure))
        #expect(encrypted.url.absoluteString == "https://birds.example/path?q=1")
        #expect(!NavigationPolicy.allows(insecure, mainFrame: true, allowsLocal: false))
        #expect(LinkPrivacy.upgrade(URL(string: "http" + "://birds.example:8080/path")) == nil)
        var spoof = try #require(URLComponents(string: "http://birds.example"))
        spoof.user = "fake"
        let credentialURL = try #require(spoof.url)
        #expect(LinkPrivacy.upgrade(credentialURL) == nil)
    }

    @Test func `A cleartext offer is tied to the exact failed upgrade and an unmodified GET`() throws {
        let input = try #require(AddressInput.destination("http://birds.local:80/nest"))
        let offer = try #require(input.upgrade)
        #expect(offer.site == "birds.local:80")
        #expect(input.url.absoluteString == "https://birds.local/nest")
        let failure = URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: input.url])
        #expect(offer.permits(failure))
        #expect(!offer.permits(URLError(.timedOut)))
        #expect(WebAddress(input.url)?.upgrade == nil)
        let other = try #require(URL(string: "https://birds.local/other"))
        #expect(!offer.permits(URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: other])))
        #expect(offer.matches(URLRequest(url: offer.plain)))
        for name in ["Authorization", "Cookie", "Referer", "Proxy-Authorization"] {
            var request = URLRequest(url: offer.plain)
            request.setValue("sample", forHTTPHeaderField: name)
            #expect(!offer.matches(request))
        }
        var request = URLRequest(url: offer.plain)
        request.httpBody = Data([1])
        #expect(!offer.matches(request))
        request.httpBody = nil
        request.httpMethod = "POST"
        #expect(!offer.matches(request))
        #expect(AddressInput.destination("http://birds.local/nest?code=sample")?.upgrade == nil)
        #expect(AddressInput.destination("http://birds.local/nest#private")?.upgrade == nil)
    }

    @Test(arguments: [
        ("localhost:8080", true), ("127.0.0.1:5173", true), ("[::1]:9090", true),
        ("localhost", false), ("localhost:443", false), ("localhost.local:8080", false),
        ("birds:8080", false), ("birds.local:8080", false),
    ])
    func `Only explicitly typed local ports qualify for a protocol mismatch`(authority: String, allowed: Bool) throws {
        let address = try #require(AddressInput.destination("http://" + authority))
        let offer = try #require(address.upgrade)
        let failure = URLError(.secureConnectionFailed, userInfo: [NSURLErrorFailingURLErrorKey: address.url])
        #expect(offer.permits(failure) == allowed)
        let linked = try #require(WebAddress.submitted(offer.plain)?.upgrade)
        #expect(!linked.permits(failure))
        for code in [
            URLError.Code.serverCertificateUntrusted, .serverCertificateHasBadDate,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRequired,
            .clientCertificateRejected, .appTransportSecurityRequiresSecureConnection,
        ] {
            let trust = URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: address.url])
            #expect(!offer.permits(trust))
            let nested = URLError(
                .secureConnectionFailed,
                userInfo: [
                    NSURLErrorFailingURLErrorKey: address.url, NSUnderlyingErrorKey: trust as NSError,
                ])
            #expect(!offer.permits(nested))
        }
    }

    @Test(arguments: ["http://localhost:8080/nest", "http://birds.local/nest"])
    func `A certificate failure in any branch prevents the HTTP warning`(target: String) throws {
        let address = try #require(AddressInput.destination(target))
        let offer = try #require(address.upgrade)
        let reason: URLError.Code = target.contains("localhost") ? .secureConnectionFailed : .timedOut
        let refused = URLError(.cannotConnectToHost) as NSError
        func failure(_ causes: [NSError]) -> URLError {
            URLError(
                reason,
                userInfo: [
                    NSURLErrorFailingURLErrorKey: address.url,
                    NSUnderlyingErrorKey: refused,
                    NSMultipleUnderlyingErrorsKey: causes,
                ])
        }
        let nested = URLError(
            .cannotConnectToHost,
            userInfo: [
                NSUnderlyingErrorKey: URLError(.serverCertificateUntrusted) as NSError
            ])
        #expect(!offer.permits(failure([refused, nested as NSError])))
        // The system's own TLS code reports by number. A certificate problem never leads to HTTP.
        for code in [errSSLXCertChainInvalid, errSSLUnknownRootCert, errSSLHostNameMismatch, errSecCertificateRevoked] {
            #expect(!offer.permits(failure([refused, NSError(domain: NSOSStatusErrorDomain, code: Int(code))])))
        }
        let mismatch = NSError(domain: NSOSStatusErrorDomain, code: Int(errSSLPeerProtocolVersion))
        #expect(offer.permits(failure([refused, mismatch])))
        #expect(offer.permits(failure([refused])))
        #expect(!offer.permits(failure(Array(repeating: refused, count: 9))))
    }

    /// Unencrypted pages open only from this device or its own network.
    ///
    /// A public name must not look like a local one.
    @Test(arguments: [
        ("10.1.2.3", true), ("172.16.0.1", true), ("172.31.255.254", true), ("192.168.1.1:8080", true),
        ("[fc00::1]", true), ("[fdff::1]:8080", true), ("[::1]", true), ("localhost", true), ("127.0.0.1", true),
        ("router.local", true), ("ROUTER.LOCAL", true), ("router", true),
        ("birds.example", false), ("8.8.8.8", false), ("172.15.0.1", false), ("172.32.0.1", false),
        ("192.169.1.1", false), ("127.0.0.2", false), ("[fe80::1]", false), ("[2001:db8::1]", false),
        ("[::ffff:8.8.8.8]", false), ("127.example.com", false), ("192.168.1.1.example.com", false),
        ("router.local.example.com", false), ("notlocal", true), ("example.notlocal", false),
        // One number or a short form is a whole public address, not the name of a device.
        ("134744072", false), ("0x08080808", false), ("8.8", false), ("010.0.0.1", false), ("router.", false),
    ])
    func `Only a device on the person’s own network can offer an unencrypted visit`(host: String, local: Bool) throws {
        let text = "http://" + host + "/"
        #expect((AddressInput.destination(text)?.upgrade != nil) == local)
        #expect((HTTPDestination.exception(text) != nil) == local)
        if let url = URL(string: text) { #expect(HTTPDestination.isLocal(url) == local) }
        // A website’s link never offers more than a typed address.
        if !local, let url = URL(string: text) { #expect(WebAddress.submitted(url)?.upgrade == nil) }
        // Only a public site asked for over HTTP needs the explanation. A malformed name is refused before that.
        if let address = AddressInput.destination(text) { #expect(address.askedForHTTP == !local) }
        #expect(AddressInput.destination(host + "/")?.askedForHTTP != true)
        #expect(AddressInput.destination("https://" + host + "/")?.askedForHTTP != true)
    }

    @Test func `A typed router address with a fragment gets an offer without it`() throws {
        let address = try #require(AddressInput.destination("192.168.8.1/#/login"))
        let offer = try #require(address.upgrade)
        #expect(offer.isRouter && offer.plain.absoluteString == "http" + "://192.168.8.1/")
        #expect(offer.secure.absoluteString == "https://192.168.8.1/")
        // WebKit names the failed address with or without what was typed.
        for failed in [address.url, offer.secure] {
            for code in [URLError.Code.cannotConnectToHost, .timedOut] {
                #expect(offer.permits(URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: failed])))
            }
            let trust = URLError(.serverCertificateUntrusted, userInfo: [NSURLErrorFailingURLErrorKey: failed])
            #expect(!offer.permits(trust))
        }
    }

    @Test func `A form in a private visit posts only to the same device and port`() throws {
        let visit = try #require(AddressInput.destination("http://192.168.8.1:8080/")?.upgrade)
        func request(_ text: String, _ method: String = "POST") throws -> URLRequest {
            var request = URLRequest(url: try #require(URL(string: text)))
            request.httpMethod = method
            request.httpBody = Data([1])
            return request
        }
        #expect(visit.allowsRouterNavigation(try request("http://192.168.8.1:8080/login"), form: true))
        #expect(!visit.allowsRouterNavigation(try request("http://192.168.8.1:8080/login")))
        #expect(!visit.allowsRouterNavigation(try request("http://192.168.8.1:8080/login", "PUT"), form: true))
        for other in [
            "http://192.168.8.1/login", "http://192.168.8.1:8081/login", "http://192.168.8.2:8080/login",
            "https://192.168.8.1:8080/login", "http://birds.example:8080/login",
        ] {
            #expect(!visit.allowsRouterNavigation(try request(other), form: true))
        }
        var signed = try request("http://192.168.8.1:8080/login")
        signed.setValue("sample", forHTTPHeaderField: "Authorization")
        #expect(!visit.allowsRouterNavigation(signed, form: true))
        let named = try #require(AddressInput.destination("http://router.local/")?.upgrade)
        #expect(!named.allowsRouterNavigation(try request("http://router.local/"), form: true))
    }

    /// A choice saved with another spelling of the same address keeps working.
    @Test func `Saved IPv6 exceptions keep working`() async {
        let list = HTTPExceptions(read: { ["[2001:0db8:0::1]:8080", "birds.example:80"] })
        await list.prepare()
        #expect(!list.failed && list.sites == ["[2001:db8::1]:8080", "birds.example:80"])
        #expect(list.allows("[2001:db8::1]:8080"))
        let broken = HTTPExceptions(read: { ["[2001:db8::zz]:8080"] })
        await broken.prepare()
        #expect(broken.failed && broken.sites.isEmpty)
    }

    @Test func `Forgetting a host removes its exceptions on every port`() async {
        var stored: Set = ["birds.example:80", "birds.example:8080", "docs.birds.example:80"]
        let list = HTTPExceptions(read: { stored }, save: { stored = $0 })
        #expect(await list.forget(host: "Birds.example"))
        #expect(list.sites == ["docs.birds.example:80"] && stored == list.sites)
        let broken = HTTPExceptions(read: { ["invalid"] })
        #expect(await broken.forget(host: "birds.example") == false)
        let full = HTTPExceptions(read: { ["birds.example:80"] }, save: { _ in throw LocalStorage.Failure.invalid })
        #expect(await full.forget(host: "birds.example") == false)
    }

    /// A tracker on another port is still that tracker, and a longer name is another site.
    @Test func `Starter rules cover every port`() throws {
        struct Rule: Decodable {
            struct Trigger: Decodable {
                let filter: String
                enum CodingKeys: String, CodingKey { case filter = "url-filter" }
            }
            let trigger: Trigger
        }
        let rules = try JSONDecoder().decode([Rule].self, from: Data(StarterRules.source.utf8))
        let filters = try rules.map { try Regex($0.trigger.filter) }
        for address in ["https://stats.doubleclick.net/x", "https://doubleclick.net:8443/x"] {
            #expect(filters.contains { address.firstMatch(of: $0) != nil })
        }
        for address in ["https://doubleclick.net.birds.example/x", "https://birds.example/doubleclick.net/"] {
            #expect(!filters.contains { address.firstMatch(of: $0) != nil })
        }
    }

    /// An exception saved before public names were refused doesn’t break the list, and opens nothing.
    @Test func `A saved public exception still loads but no longer opens a page`() async throws {
        let list = HTTPExceptions(read: { ["birds.example:80", "router.local:80"] })
        await list.prepare()
        #expect(!list.failed && list.allows("router.local:80"))
        #expect(AddressInput.destination("http://birds.example/")?.upgrade == nil)
    }

    @Test func `Exceptions are local, exact, revocable and fail closed`() async {
        let list = HTTPExceptions()
        let other = HTTPExceptions()
        let name = "birds.example:80"
        #expect(await list.change(name, allow: true))
        await other.prepare()
        #expect(list.allows(name))
        #expect(!list.allows("birds.example:8080"))
        #expect(!list.allows("young.birds.example:80"))
        #expect(!other.allows(name))
        #expect(!(await list.change("*.example:80", allow: true)))
        #expect(await list.change(name, allow: false))
        #expect(!list.allows(name))
        let unavailable = HTTPExceptions(save: { _ in throw LocalStorage.Failure.invalid })
        #expect(!(await unavailable.change(name, allow: true)))
        #expect(!unavailable.allows(name))
    }

    @Test func `An open private tab never gets a saved list`() async throws {
        let window = PrivateSession(offlineDocument: "<p>Private</p>")
        defer { window.tabs.shutdown() }
        await window.tabs.restore(UUID())
        let address = try #require(AddressInput.destination("http://birds.example"))
        try #require(window.tabs.visitFromStart(address))
        let page = try #require(window.tabs.current)
        #expect(page.navigation.httpExceptions == nil)
    }

    @Test func `Link exceptions never follow a person to a different space`() {
        let a = WebKitStorage()
        let b = WebKitStorage()
        a.links.toggle("birds.example")
        #expect(!a.links.cleans("birds.example"))
        #expect(a.links.cleans("birds.example:444"))
        #expect(b.links.cleans("birds.example"))
        a.links.clear()
        #expect(a.links.cleans("birds.example"))
    }

    @Test func `Private browsing keeps upgrade protection and asks sites not to sell data`() throws {
        let page = WebKitPage(storage: WebKitStorage())
        defer { page.close() }
        let view = try #require(page.open { _ in } as? WKWebView)
        let prefs = try #require(view.configuration.defaultWebpagePreferences)
        #expect(prefs.preferredHTTPSNavigationPolicy == .errorOnFailure)
        if #available(macOS 27, *) { #expect(prefs.globalPrivacyControlEnabled) }
        #expect(view.configuration.webExtensionController == nil)
    }
}
