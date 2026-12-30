import Foundation
import PDFKit
import Testing
import WebKit

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Tests the boundary between navigation requests and committed content.
///
/// Launches one simulated page case at a time to keep sanitizer runs within the same deadlines.
@Suite(.serialized)
@MainActor struct NavigationTests {
    @Test func `A child navigation cannot replay a body or downgrade transport`() throws {
        let url = try #require(URL(string: "https://birds.example/field"))
        var request = URLRequest(url: url)
        #expect(NavigationPolicy.child(request)?.url == url)
        request.httpMethod = "POST"
        #expect(NavigationPolicy.child(request) == nil)
        request.httpMethod = "GET"
        request.httpBody = Data([1])
        #expect(NavigationPolicy.child(request) == nil)
        request.httpBodyStream = InputStream(data: Data([2]))
        #expect(NavigationPolicy.child(request) == nil)
        for value in ["about:blank", "http://birds.example/", "https://user@example.org/", "file:///tmp/"] {
            let address = try #require(URL(string: value))
            #expect(NavigationPolicy.child(URLRequest(url: address)) == nil)
        }
    }

    @Test func `A second typed destination stays on the simulated page`() async throws {
        let first = try #require(AddressInput.destination("shore.example/"))
        let next = try #require(AddressInput.destination("marsh.example/path"))
        let engine = WebKitPage(
            restoration: PageRestoration(address: first), simulated: "<title>Offline marsh</title><p>Field notes</p>")
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready && view.url == first.url)
        ready = false
        engine.perform(.visit(next))
        let second = ContinuousClock.now + .seconds(10)
        while !ready && .now < second { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        #expect(view.url == next.url)
        #expect(view.title == "Offline marsh")
    }

    #if os(macOS)
        @Test func `A paginated thirty thousand point page keeps its last line`() async throws {
            let source = try #require(AddressInput.destination("shore.example"))
            let body = (0..<60).map { "<section style='height:500px'>Marker\($0)End</section>" }.joined()
            let engine = WebKitPage(
                restoration: PageRestoration(address: source),
                simulated: "<!doctype html><body style='margin:0'>" + body + "</body>")
            defer { engine.close() }
            var ready = false
            let view = try #require(engine.open { ready = $0 } as? WKWebView)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 640, height: 480), styleMask: .borderless,
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            defer { window.close() }
            let limit = ContinuousClock.now + .seconds(10)
            while !ready && .now < limit { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready)
            view.layoutSubtreeIfNeeded()
            let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
            defer { try? FileManager.default.removeItem(at: file) }
            let operation = try #require(PagePrinting.operation(view, file: file))
            try #require(operation.printInfo.jobDisposition == .save && !operation.showsPrintPanel)
            operation.showsProgressPanel = false
            try #require(await PagePrinting.save(operation, in: window))
            let pdf = try #require(PDFDocument(url: file))
            #expect(pdf.pageCount > 1)
            if pdf.string?.contains("Marker59End") != true {
                Attachment.record(try Data(contentsOf: file), named: "Synthetic pagination.pdf")
            }
            let text = try #require(pdf.string)
            for index in 0..<60 { #expect(text.contains("Marker\(index)End")) }
        }
    #endif

    private final class LeaveDecision: NSObject, WKNavigationDelegate {
        let engine: WebKitPage
        var decision: WKNavigationActionPolicy?

        init(_ engine: WebKitPage) { self.engine = engine }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            decision = await engine.webView(view, decidePolicyFor: action)
            return .cancel
        }
    }

    @Test(arguments: ["open", "closed", "oversized", "absent", "embedded"], [false, true])
    func `Untouched components are quiet except during conservative sign in`(mode: String, signIn: Bool) async throws {
        let address = try #require(AddressInput.destination("example.com/notes"))
        let html =
            switch mode {
            case "absent": "<title>Empty</title>"
            case "oversized": String(repeating: "<br>", count: 50_001)
            case "embedded": "<iframe srcdoc='<textarea>Notes</textarea>'></iframe>"
            default: "<div><template shadowrootmode='\(mode)'><textarea>Draft</textarea></template></div>"
            }
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
        defer { engine.close() }
        if signIn { engine.status.finishAuthentication = { _ in false } }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let loadDeadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < loadDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let item = try #require(view.backForwardList.currentItem)
        // The sign-in view has no edit observer. It must still cancel on an ambiguous detached form.
        let allowed = !signIn || mode == "absent"
        #expect(await engine.webView(view, shouldGoTo: item, willUseInstantBack: true) == allowed)
        let decision = LeaveDecision(engine)
        view.navigationDelegate = decision
        let next = try #require(URL(string: "https://example.com/next"))
        view.loadSimulatedRequest(URLRequest(url: next), responseHTML: "<p>Next</p>")
        let policyDeadline = ContinuousClock.now + .seconds(10)
        while decision.decision == nil && .now < policyDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(decision.decision == (allowed ? .allow : .cancel))
        #expect(view.url == address.url)
    }

    @Test func `Missing or detached observers never certify a document as clean`() async {
        let first = WKWebView()
        let second = WKWebView()
        let edits = PageEdits()
        edits.attach(first)
        #expect(await !edits.isClean(first))
        #expect(await !edits.isClean(second))
        edits.detach()
        #expect(await !edits.isClean(first))
    }

    @Test func `A replacement can start after cancellation without losing the first page callback`() async throws {
        var request: WKNavigation?
        let engine = WebKitPage { view, html in
            request = view.loadHTMLString(html, baseURL: nil)
            return request
        }
        defer { engine.close() }
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while request == nil && .now < deadline { await Task.yield() }
        let first = try #require(request)
        engine.webView(view, didFailProvisionalNavigation: first, withError: URLError(.cancelled))
        #expect(outcomes.isEmpty)
        let replacement = try #require(view.loadHTMLString("<p>Replacement</p>", baseURL: nil))
        engine.webView(view, didStartProvisionalNavigation: replacement)
        engine.webView(view, didFailProvisionalNavigation: first, withError: URLError(.cancelled))
        try await Task.sleep(for: .milliseconds(350))
        #expect(!outcomes.contains(false))
        #expect(engine.status.failure == nil)
    }

    @Test func `A first document that fails after commit ends the loading screen`() async throws {
        var request: WKNavigation?
        let engine = WebKitPage { view, html in
            request = view.loadHTMLString(html, baseURL: nil)
            return request
        }
        defer { engine.close() }
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(3)
        while request == nil && .now < deadline { await Task.yield() }
        let navigation = try #require(request)
        // Simulate the published location between the initial commit and completion.
        engine.status.location = .local
        engine.webView(view, didFail: navigation, withError: URLError(.networkConnectionLost))
        #expect(outcomes == [false])
        #expect(engine.status.location == .empty)
        #expect(engine.status.progress == nil)
    }

    @Test(arguments: [
        "about:blank", "javascript:void(0)", "data:text/plain,example", "file:///example",
        "mailto:test@example.com", "other://example.com", "https://other.example@example.com",
        "http://example.com", "blob:https://example.com/sample",
    ])
    func `Links and redirects cannot replace the top page with an unsafe destination`(input: String) throws {
        let url = try #require(URL(string: input))
        #expect(!NavigationPolicy.allows(url, mainFrame: true, allowsLocal: false))
    }

    @Test func `A popup cannot claim an address even when the destination is HTTPS`() throws {
        let url = try #require(URL(string: "https://example.com/"))
        #expect(!NavigationPolicy.allows(url, mainFrame: nil, allowsLocal: true))
        #expect(NavigationPolicy.allows(url, mainFrame: true, allowsLocal: false))
        #expect(NavigationPolicy.allows(url, mainFrame: false, allowsLocal: false))
    }

    @Test func `Blank frames are limited to embedded content and the local load`() throws {
        let blank = try #require(URL(string: "about:blank"))
        #expect(NavigationPolicy.allows(blank, mainFrame: false, allowsLocal: false))
        #expect(NavigationPolicy.allows(blank, mainFrame: true, allowsLocal: true))
        #expect(!NavigationPolicy.allows(blank, mainFrame: nil, allowsLocal: true))
        #expect(!NavigationPolicy.allows(nil, mainFrame: true, allowsLocal: true))
    }

    /// Every spelling of one IPv6 address is one site, as in both engines.
    @Test(arguments: [
        ("[2001:0db8:0:0:0:0:0:1]", "[2001:db8::1]"), ("[2001:DB8::1]:8443", "[2001:db8::1]:8443"),
        ("[0:0:0:0:0:0:0:1]", "[::1]"), ("[::]", "[::]"), ("[2001:db8:0:0:1:0:0:1]", "[2001:db8::1:0:0:1]"),
        ("[2001:db8:0:1:1:1:1:1]", "[2001:db8:0:1:1:1:1:1]"), ("[::ffff:192.0.2.1]", "[::ffff:c000:201]"),
        ("[1:0:0:2:0:0:0:3]", "[1:0:0:2::3]"), ("example.com:8443", "example.com:8443"),
    ])
    func `An IPv6 site has one spelling`(typed: String, site: String) throws {
        let url = try #require(URL(string: "https://" + typed + "/path"))
        #expect(WebAddress(url)?.authority == site)
        #expect(WebAddress.current(typed.lowercased()) == site)
        #expect(WebAddress.current(site) == site)
    }

    @Test(arguments: [
        ("idp.example.com", "login.example.com", true), ("example.com", "example.com", true),
        ("ads.example.net", "login.example.com", false), ("a.co.uk", "b.co.uk", false),
        ("one.github.io", "two.github.io", false), ("192.0.2.1", "192.0.2.1", true),
        ("198.51.2.1", "192.0.2.1", false), ("[::1]", "[::2]", false), ("com", "example.com", false),
    ])
    func `Only one owner’s hosts speak for each other`(first: String, second: String, same: Bool) {
        #expect(DomainOwner.sameOwner(first, second) == same)
        #expect(DomainOwner.sameOwner(second, first) == same)
    }

    @Test func `Only an HTTPS document with trust and no mixed content can be secure`() throws {
        let url = try #require(URL(string: "https://example.com/"))
        let address = try #require(WebAddress(url))
        for trusted in [false, true] {
            for encrypted in [false, true] {
                #expect(
                    PageLocation.committed(url, trusted: trusted, encrypted: encrypted)
                        == .web(address, secure: trusted && encrypted))
            }
        }
        let plain = try #require(URL(string: "http://example.com/"))
        let insecure = try #require(WebAddress(plain))
        #expect(PageLocation.committed(plain, trusted: true, encrypted: true) == .web(insecure, secure: false))
        #expect(PageLocation.committed(nil, trusted: true, encrypted: true) == .empty)
    }

    @Test(arguments: [false, true])
    func `Stop does not report a failed navigation`(afterCommit: Bool) async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let url = try #require(URL(string: "https://example.com/"))
        let request = view.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p>Saved</p>")
        engine.webView(view, didStartProvisionalNavigation: request)
        #expect(engine.status.isLoading)
        engine.perform(.stop)
        if afterCommit {
            engine.webView(view, didFail: request, withError: URLError(.cancelled))
        } else {
            engine.webView(view, didFailProvisionalNavigation: request, withError: URLError(.cancelled))
        }
        #expect(!engine.status.isLoading)
        #expect(!engine.status.failed)
        #expect(loaded)
    }

    private final class UnusedDownloads: TransferReceiver {
        func receive(_ transfer: any FileTransfer) { Issue.record("The synthetic response must not start a download") }
    }

    @Test(arguments: [true, false], ["WebKitErrorDomain", NSURLErrorDomain])
    func `Only a download policy interruption keeps the displayed document`(download: Bool, domain: String) async throws
    {
        let address = try #require(AddressInput.destination("files.example/list"))
        let target = try #require(URL(string: "https://files.example/sample"))
        let engine = WebKitPage(
            restoration: PageRestoration(address: address),
            simulated: "<a href='https://files.example/sample'>Get file</a>")
        defer { engine.close() }
        let rules = ScriptPolicy(readSpace: { ([], ["files.example"]) })
        engine.status.scripts = rules
        let downloads = UnusedDownloads()
        engine.status.downloads = downloads
        var outcomes: [Bool] = []
        let view = try #require(engine.open { outcomes.append($0) } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while outcomes.isEmpty && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(outcomes == [true])
        let previous = engine.status.location
        let delegate = LeaveDecision(engine)
        view.navigationDelegate = delegate
        // WebKit supplies the link action; its network load is cancelled by the fixture.
        _ = try await view.evaluateJavaScript(
            "document.querySelector('a').click()", in: nil, contentWorld: .defaultClient)
        let actionDeadline = ContinuousClock.now + .seconds(10)
        while delegate.decision == nil && .now < actionDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(delegate.decision == .allow)
        let navigation = view.loadSimulatedRequest(URLRequest(url: target), responseHTML: "<p>Offline</p>")
        engine.webView(view, didStartProvisionalNavigation: navigation)
        #expect(engine.status.awaitingSiteCommit)
        #expect(engine.status.siteDetailsSite == nil)
        let granted = PrivateWebKit.live.setAutoplay(true, on: WKWebpagePreferences()).isApplied
        try #require(engine.status.runningAutoplay == granted)
        let response = URLResponse(
            url: target, mimeType: download ? "application/pdf" : "text/html", expectedContentLength: 200,
            textEncodingName: nil)
        try #require(engine.responsePolicy(response, main: true, displayable: true) == (download ? .download : .allow))
        // Change the rule after policy has accepted the response, while the transfer is still pending.
        rules.setAutoplay("files.example", allow: false)
        #expect(engine.status.runningAutoplay == granted)
        // WebKit's policy domain reports FrameLoadInterruptedByPolicyChange (102) when converting a page load.
        let error = NSError(domain: domain, code: 102)
        engine.webView(view, didFailProvisionalNavigation: navigation, withError: error)
        let converted = download && domain == "WebKitErrorDomain"
        #expect(engine.status.failure == (converted ? nil : .unavailable))
        #expect(engine.status.failed == !converted)
        #expect(!engine.status.isLoading)
        #expect(engine.status.location == previous)
        #expect(outcomes == [true])
        if converted {
            #expect(!engine.status.awaitingSiteCommit)
            #expect(!engine.status.runningAutoplay)
            // The old navigation can report again without an associated navigation object.
            engine.webView(view, didFailProvisionalNavigation: nil, withError: error)
            #expect(engine.status.failure == nil)
            let replacement = view.loadSimulatedRequest(URLRequest(url: target), responseHTML: "<p>Next</p>")
            engine.webView(view, didStartProvisionalNavigation: replacement)
            engine.webView(view, didFailProvisionalNavigation: replacement, withError: error)
            #expect(engine.status.failure == .unavailable)
        }
        withExtendedLifetime(downloads) {}
    }

    @Test func `Back and forward within one document update the address without a pending load`() async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let base = try #require(URL(string: "https://example.com/"))
        let section = try #require(URL(string: "https://example.com/#section"))
        loaded = false
        view.loadSimulatedRequest(
            URLRequest(url: base), responseHTML: "<a href='#section'>Go</a><p id='section'>Saved</p>")
        let pageDeadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < pageDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        _ = try await view.evaluateJavaScript(
            "document.querySelector('a').click()", in: nil, contentWorld: .defaultClient)
        let anchorDeadline = ContinuousClock.now + .seconds(10)
        while view.url != section && .now < anchorDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(view.url == section)
        for (command, url) in [(PageCommand.back, base), (.forward, section)] {
            if command == .forward {
                let forwardDeadline = ContinuousClock.now + .seconds(10)
                while !engine.status.canGoForward && .now < forwardDeadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(engine.status.canGoForward)
            }
            engine.perform(command)
            let moveDeadline = ContinuousClock.now + .seconds(10)
            while view.url != url && .now < moveDeadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(view.url == url)
            #expect(!engine.status.failed)
            #expect(!engine.status.isLoading)
            #expect(engine.status.location == PageLocation.committed(url, trusted: false, encrypted: false))
        }
    }

    @Test func `A slow provisional request cannot change the previous site or its trust`() async throws {
        let engine = WebKitPage()
        defer { engine.close() }
        var loaded = false
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        #if os(macOS)
            #expect(view.allowsBackForwardNavigationGestures)
        #else
            // The app draws its own swipe, which follows the finger with the page’s picture.
            #expect(!view.allowsBackForwardNavigationGestures)
        #endif
        #expect(view.configuration.defaultWebpagePreferences.preferredHTTPSNavigationPolicy == .errorOnFailure)
        let url = try #require(URL(string: "https://current.example/"))
        let other = try #require(URL(string: "https://next.example/"))
        let document = "<title>other.example</title><p>Saved document</p>"
        loaded = false
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: document)
        let commitDeadline = ContinuousClock.now + .seconds(10)
        while !loaded && .now < commitDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(loaded)
        let original = try #require(WebAddress(url))
        #expect(engine.status.location == .web(original, secure: false))
        let pending = view.loadSimulatedRequest(URLRequest(url: other), responseHTML: document)
        engine.webView(view, didStartProvisionalNavigation: pending)
        #expect(engine.status.location == .web(original, secure: false))
        engine.webView(view, didFailProvisionalNavigation: pending, withError: URLError(.timedOut))
        #expect(engine.status.failed)
        #expect(engine.status.location == .web(original, secure: false))
        engine.close()
        #expect(engine.status.location == .empty)
        #expect(engine.status.progress == nil)
    }
}
