import Foundation
import Testing
import WebKit
@testable import Plume

/// Exercises sleep checks with real WebKit and simulated responses.
///
/// Launches one simulated page case at a time to keep sanitizer runs within the same deadlines.
@Suite(.serialized)
@MainActor struct PageSleepTests {
    @Test(arguments: [
        "<div><template shadowrootmode='open'><input></template></div>",
        "<div><template shadowrootmode='closed'><textarea>Draft</textarea></template></div>",
        "<textarea>Draft</textarea>", "<input>", "<div contenteditable></div>", "<iframe></iframe>", "<p>Read only</p>",
    ])
    func `A page that could hold edits stays awake`(html: String) async throws {
        let page = WebKitPage()
        defer { page.close() }
        var finished = false
        let view = try #require(page.open { finished = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !finished && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(finished)
        finished = false
        let url = try #require(URL(string: "https://example.com/"))
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
        let documentDeadline = ContinuousClock.now + .seconds(10)
        while !finished && .now < documentDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(finished)
        let transfer = await page.prepareForSleep(allowPicture: true)
        if #available(macOS 27, *), html.hasPrefix("<p>") {
            #expect(transfer?.address?.url == url)
            #expect(transfer?.interaction != nil)
            // Simulating a secure URL supplies no authenticated server.
            #expect(view.serverTrust == nil)
            #expect(transfer?.picture == nil)
        } else {
            #expect(transfer == nil)
        }
    }

    @Test func `A scripted field stays live across width changes`() async throws {
        let address = try #require(AddressInput.destination("shore.example"))
        let page = WebKitPage(
            restoration: PageRestoration(address: address),
            simulated: "<meta name='viewport' content='width=device-width'><main>Offline</main>"
                + "<script>document.body.append(document.createElement('input'))</script>")
        page.status.scripts = ScriptPolicy()
        defer { page.close() }
        var ready = false
        let view = try #require(page.open { ready = $0 } as? WKWebView)
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready && page.status.runningScripts)
        #if os(macOS)
            let surface = try #require(view as? any ShieldedPage)
        #endif
        for edge in [0, 62, 124, 186, 248, 124, 0] {
            #if os(macOS)
                surface.leadingInset = CGFloat(edge)
            #else
                // The page itself makes room for a sidebar there.
                view.frame.size.width = CGFloat(640 - edge)
            #endif
            let limit = ContinuousClock.now + .seconds(2)
            var width: Int?
            repeat {
                width = try await view.evaluateJavaScript("innerWidth", in: nil, contentWorld: .defaultClient) as? Int
                if width == 640 - edge { break }
                try await Task.sleep(for: .milliseconds(10))
            } while .now < limit
            #expect(width == 640 - edge)
        }
        view.frame = CGRect(x: 0, y: 0, width: 420, height: 400)
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        #expect(page.open { _ in } === view)
        #expect(await page.prepareForSleep(allowPicture: true) == nil)
    }

    private func offlinePage(restoring state: PageRestoration, html: String) -> WebKitPage {
        WebKitPage(restoration: state, simulated: html) { view, _ in
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    @Test(arguments: [false, true])
    func `A sleeping document resumes its vertical position`(website: Bool) async throws {
        let html = """
            <meta name='viewport' content='width=device-width, initial-scale=1'>
            <main style='height:3000px'>Offline notes</main>
            """
        let url = try #require(URL(string: "https://example.com/notes"))
        let first = WebKitPage { view, _ in view.loadHTMLString(html, baseURL: nil) }
        defer { first.close() }
        var ready = false
        let view = try #require(first.open { ready = $0 } as? WKWebView)
        view.frame = CGRect(x: 0, y: 0, width: 640, height: 400)
        let deadline = ContinuousClock.now + .seconds(8)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        if website {
            ready = false
            view.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
            let siteDeadline = ContinuousClock.now + .seconds(8)
            while !ready && .now < siteDeadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(ready)
        }
        #if os(iOS)
            // The first layout can reset a scroll made immediately after the navigation finishes.
            let layoutDeadline = ContinuousClock.now + .seconds(2)
            while view.scrollView.contentSize.height < 3000 && .now < layoutDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(view.scrollView.contentSize.height >= 3000)
        #endif
        let y = try await view.evaluateJavaScript("scrollTo(0, 540); scrollY", in: nil, contentWorld: .defaultClient)
        try #require(y as? Int == 540)
        let result = await first.prepareForSleep(allowPicture: true)
        if #unavailable(macOS 27), website {
            #expect(result == nil)
            return
        }
        let state = try #require(result)
        #expect(state.offset?.y == 540)
        first.close()
        let next = offlinePage(restoring: state, html: html)
        defer { next.close() }
        ready = false
        let restored = try #require(next.open { ready = $0 } as? WKWebView)
        restored.frame = view.frame
        let restoreDeadline = ContinuousClock.now + .seconds(8)
        while !ready && .now < restoreDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        var after: Int?
        // iPhone and iPad move the page with their own scroll view, which follows a moment later.
        let scrollDeadline = ContinuousClock.now + .seconds(2)
        repeat {
            after = try await restored.evaluateJavaScript("scrollY", in: nil, contentWorld: .defaultClient) as? Int
            if after != 540 { try await Task.sleep(for: .milliseconds(10)) }
        } while after != 540 && .now < scrollDeadline
        #expect(after == 540)
        #expect(restored.url == (website ? url : URL(string: "about:blank")))
    }

    @Test func `A different committed page hides the picture before load completion`() throws {
        let engine = WebKitPage()
        let address = try #require(AddressInput.destination("birds.example"))
        let other = try #require(AddressInput.destination("nests.example"))
        let model = BrowserModel(engine: engine, restoration: PageRestoration(address: address, picture: .fixture))
        engine.status.location = .web(address, secure: false)
        #expect(model.picture != nil)
        engine.status.location = .web(other, secure: true)
        #expect(model.picture == nil)
    }

    @Test func `Sleeping releases a real web view and its picture can cover a fresh article`() async throws {
        let page = WebKitPage()
        weak var released: WKWebView?
        let transfer: PageRestoration
        let deadline = ContinuousClock.now + .seconds(10)
        do {
            var finished = false
            let view = try #require(page.open { finished = $0 } as? WKWebView)
            view.frame = CGRect(x: 0, y: 0, width: 1200, height: 720)
            released = view
            while !finished && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            try #require(finished)
            let privateState = await page.prepareForSleep(allowPicture: false)
            #expect(privateState != nil)
            #expect(privateState?.picture == nil)
            let result = await page.prepareForSleep(allowPicture: true)
            transfer = try #require(result)
            let picture = try #require(transfer.picture)
            #expect(picture.size.width <= 1024)
            page.close()
        }
        let releaseDeadline = ContinuousClock.now + .seconds(10)
        while released != nil && .now < releaseDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(released == nil)
        let next = BrowserModel(engine: WebKitPage(restoration: transfer), restoration: transfer)
        defer { next.close() }
        _ = next.open()
        #expect(next.picture != nil)
        let wakeDeadline = ContinuousClock.now + .seconds(10)
        while next.phase == .loading && .now < wakeDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(next.phase == .ready)
        #expect(next.picture == nil)
        #expect(next.navigation.location == .local)
    }
}
