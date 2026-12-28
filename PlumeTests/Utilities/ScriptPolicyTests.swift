import Foundation
import Testing
import WebKit

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Exercises real page scripts with local responses and isolated observations.
///
/// Stagger the simulated page launches so the sanitizer can observe each policy decision.
@Suite(.serialized)
@MainActor struct ScriptPolicyTests {
    private final class MediaFixture {}

    #if os(macOS)
        @Test(arguments: [false, true], [false, true])
        func automaticPlayback(allowed: Bool, delayed: Bool) async throws {
            let address = try #require(AddressInput.destination("playback.example"))
            let bundle = Bundle(for: MediaFixture.self)
            let file = try #require(bundle.url(forResource: "Teal", withExtension: "mp4"))
            let clip = try Data(contentsOf: file).base64EncodedString()
            // Let the page itself try playback. Calling play from the test driver could supply a gesture.
            let html = """
                <!doctype html><meta http-equiv="Content-Security-Policy"
                    content="default-src 'none'; media-src data:; script-src 'unsafe-inline'">
                <title>Waiting</title>
                <video muted playsinline></video>
                <script>
                const video = document.querySelector("video");
                video.src = 'data:video/mp4;base64,\(clip)';
                setTimeout(() => video.play().then(() => { document.title = 'Playing'; video.pause(); })
                    .catch(error => { document.title = error.name; }), \(delayed ? 600 : 0));
                </script>
                """
            let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
            defer { engine.close() }
            engine.status.scripts = ScriptPolicy(readSpace: { ([], allowed ? ["playback.example"] : []) })
            let view = try #require(engine.open { _ in } as? WKWebView)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 360, height: 240), styleMask: .borderless,
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            let deadline = ContinuousClock.now + .seconds(5)
            while ["", "Waiting"].contains(view.title ?? "") && .now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(view.title == (engine.status.runningAutoplay ? "Playing" : "NotAllowedError"))
        }
    #endif

    #if os(macOS)
        @Test(arguments: [false, true])
        func `Revoking autoplay reaches existing and new videos in the same document`(saveFails: Bool) async throws {
            let address = try #require(AddressInput.destination("playback.example"))
            let bundle = Bundle(for: MediaFixture.self)
            let file = try #require(bundle.url(forResource: "Teal", withExtension: "mp4"))
            let clip = try Data(contentsOf: file).base64EncodedString()
            let html = """
                <!doctype html><meta http-equiv="Content-Security-Policy"
                    content="default-src 'none'; media-src data:; script-src 'unsafe-inline'">
                <title>Waiting</title><input aria-label="Draft"><video controls muted playsinline width="160"></video>
                <script>
                const first = document.querySelector('video');
                const draft = document.querySelector('input');
                const source = 'data:video/mp4;base64,\(clip)';
                first.src = source;
                async function attempt(video) {
                    try { await video.play(); video.pause(); return 'Playing'; }
                    catch (error) { return error.name; }
                }
                setTimeout(async () => { document.title = await attempt(first); }, 50);
                // This timer belongs to the page. The test runner only sets a DOM flag,
                // so neither attempt inherits the runner's synthetic user gesture.
                const watch = setInterval(async () => {
                    if (draft.dataset.next !== 'yes') return;
                    clearInterval(watch);
                    history.pushState({}, '', '/next');
                    const next = document.createElement('video');
                    next.muted = true; next.controls = true; next.width = 160;
                    next.src = source; document.body.append(next);
                    document.title = (await Promise.all([attempt(first), attempt(next)])).join(',');
                }, 100);
                </script>
                """
            let rules = ScriptPolicy(
                readSpace: { ([], ["playback.example"]) },
                saveAutoplay: { _ in if saveFails { throw LocalStorage.Failure.invalid } })
            let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
            defer { engine.close() }
            engine.status.scripts = rules
            var ready = false
            let view = try #require(engine.open { ready = $0 } as? WKWebView)
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 360, height: 240), styleMask: .borderless,
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderBack(nil)
            defer { window.close() }
            let initial = ContinuousClock.now + .seconds(8)
            while (!ready || ["", "Waiting"].contains(view.title ?? "")) && .now < initial {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(ready)
            let granted = PrivateWebKit.live.setAutoplay(true, on: WKWebpagePreferences()).isApplied
            try #require(engine.status.runningAutoplay == granted)
            try #require(view.title == (granted ? "Playing" : "NotAllowedError"))
            _ = try await view.evaluateJavaScript(
                "document.querySelector('input').value = 'Unsaved'", in: nil,
                contentWorld: .defaultClient)
            rules.setAutoplay("playback.example", allow: false)
            #expect(!rules.allowsAutoplay("playback.example"))
            #expect(!engine.status.runningAutoplay)
            await rules.flush()
            #expect(rules.playbackFailure == (saveFails ? "playback.example" : nil))
            _ = try await view.evaluateJavaScript(
                "document.querySelector('input').dataset.next = 'yes'", in: nil,
                contentWorld: .defaultClient)
            let subsequent = ContinuousClock.now + .seconds(8)
            while !(view.title ?? "").contains(",") && .now < subsequent {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(view.title == "NotAllowedError,NotAllowedError")
            #expect(view.url?.path == "/next")
            let draft = try await view.evaluateJavaScript(
                "document.querySelector('input').value", in: nil,
                contentWorld: .defaultClient)
            #expect(draft as? String == "Unsaved")
            // Unlike the page's independent timer, the WebKit driver supplies a playback gesture.
            let manual = try await view.callAsyncJavaScript(
                "const video = document.querySelector('video'); await video.play(); video.pause(); return true;",
                contentWorld: .defaultClient)
            #expect(manual as? Bool == true)
        }
    #endif

    @Test func playbackPolicy() async throws {
        let url = try #require(URL(string: "https://video.example:443/watch"))
        let site = "video.example"
        let store = LocalStorage(temporary: true, initialSpace: UUID())
        let id = try #require(try await store.spaces().first?.id)
        let rules = WindowSessions.scriptPolicy(for: id, store: store)
        await rules.prepare()
        #expect(rules.autoplaySite(url) == nil)
        rules.setAutoplay(site, allow: true)
        await rules.flush()
        let reopened = WindowSessions.scriptPolicy(for: id, store: store)
        #expect(reopened.autoplaySite(url) == nil)
        await reopened.prepare()
        #expect(reopened.autoplaySite(url) == site)
        for other in [
            "http://video.example", "https://video.example:8443", "https://video.example.invalid",
            "https://other.video.example", "https://video.example" + "@" + "other.example",
        ] {
            #expect(reopened.autoplaySite(URL(string: other)) == nil)
        }
        let privateRules = ScriptPolicy()
        await privateRules.prepare()
        #expect(privateRules.autoplaySite(url) == nil)
        privateRules.setAutoplay(site, allow: true)
        await privateRules.flush()
        #expect(privateRules.autoplaySite(url) == site)
        let failure = ScriptPolicy(saveAutoplay: { _ in throw LocalStorage.Failure.invalid })
        await failure.prepare()
        failure.setAutoplay(site, allow: true)
        await failure.flush()
        #expect(!failure.allowsAutoplay(site))
        #expect(failure.playbackFailure == site)
        let engine = WebKitPage(restoration: PageRestoration(address: WebAddress(url)), simulated: document) {
            view, _ in view.loadHTMLString(document, baseURL: nil)
        }
        engine.status.scripts = reopened
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(8)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready)
        #expect(view.configuration.mediaTypesRequiringUserActionForPlayback == .all)
        #expect(
            engine.status.runningAutoplay == PrivateWebKit.live.setAutoplay(true, on: WKWebpagePreferences()).isApplied)
        if engine.status.runningAutoplay {
            let foreign = try #require(URL(string: "https://other.example/"))
            let response = URLResponse(
                url: foreign, mimeType: "text/html", expectedContentLength: 0, textEncodingName: nil)
            #expect(engine.responsePolicy(response, main: true, displayable: true) == .cancel)
        }
        reopened.setAutoplay(site, allow: false)
        #expect(reopened.autoplaySite(url) == nil)
        await reopened.flush()
        #expect(!reopened.canResume(site))
        #expect(privateRules.autoplaySite(url) == site)
        let item = try #require(view.backForwardList.currentItem)
        #expect(await engine.webView(view, shouldGoTo: item, willUseInstantBack: false))
        let afterRevocation = WindowSessions.scriptPolicy(for: id, store: store)
        await afterRevocation.prepare()
        #expect(afterRevocation.autoplaySite(url) == nil)
    }

    @Test func `Autoplay is denied in the configuration before the first site loads`() async throws {
        let address = try #require(AddressInput.destination("play.example"))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: document)
        engine.status.scripts = ScriptPolicy()
        defer { engine.close() }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let preferences = try #require(view.configuration.defaultWebpagePreferences)
        #if !PLUME_STORE
            let supported = PrivateWebKit.live.setAutoplay(false, on: WKWebpagePreferences()).isApplied
            #expect(view.configuration.mediaTypesRequiringUserActionForPlayback == .all)
            if supported { #expect(PrivateWebKit.live.deniesAutoplay(on: preferences) == true) }
        #else
            #expect(view.configuration.mediaTypesRequiringUserActionForPlayback == .all)
            #expect(!PrivateWebKit.live.setAutoplay(false, on: preferences).isApplied)
        #endif
        let deadline = ContinuousClock.now + .seconds(8)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready)
        #expect(!engine.status.runningAutoplay)
    }

    private let document = """
        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; form-action 'none'">
        <title>Blocked</title><form><input><button>Record</button></form>
        <script>
        window.privateDraft = 'sample';
        document.title = 'Ready';
        document.querySelector('form').onsubmit = event => {
            event.preventDefault();
            document.title = 'Recorded';
        };
        </script>
        """

    @Test(arguments: ["ordinary", "blocked", "private", "missing", "local", "unavailable"])
    func `Restoration applies the destination rule before page code executes`(mode: String) async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let state = PageRestoration(address: mode == "local" ? nil : address)
        let engine = WebKitPage(restoration: state, simulated: document) { view, _ in
            view.loadHTMLString(document, baseURL: nil)
        }
        defer { engine.close() }
        if mode != "missing" {
            engine.status.scripts = ScriptPolicy(read: {
                if mode == "unavailable" { throw LocalStorage.Failure.invalid }
                return mode == "blocked" ? ["birds.example"] : []
            })
        }
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let title = try await view.evaluateJavaScript("document.title", in: nil, contentWorld: .defaultClient)
        try #require(title as? String == ((mode == "ordinary" || mode == "private") ? "Ready" : "Blocked"))
        #expect(engine.status.runningScripts == (mode == "ordinary" || mode == "private"))
        let isolated = try await view.evaluateJavaScript("typeof privateDraft", in: nil, contentWorld: .defaultClient)
        #expect(isolated as? String == "undefined")
        if mode == "ordinary" || mode == "private" {
            let result = try await view.evaluateJavaScript(
                "document.querySelector('button').click(); document.title", in: nil, contentWorld: .defaultClient)
            #expect(result as? String == "Recorded")
            _ = try await view.evaluateJavaScript(
                "document.body.replaceChildren()", in: nil, contentWorld: .defaultClient)
            #expect(await engine.prepareForSleep(allowPicture: true) == nil)
        }
    }

    @Test func `Instant Back cannot reclassify a document after storage recovers`() async throws {
        var unavailable = true
        let policy = ScriptPolicy(read: {
            if unavailable { throw LocalStorage.Failure.invalid }
            return []
        })
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: "<title>Notes</title>")
        defer { engine.close() }
        engine.status.scripts = policy
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        try #require(!engine.status.runningScripts)
        let item = try #require(view.backForwardList.currentItem)
        unavailable = false
        await policy.prepare()
        try #require(policy.allows("birds.example"))
        #expect(await !engine.webView(view, shouldGoTo: item, willUseInstantBack: true))
        #expect(!engine.status.runningScripts)
    }

    @Test(arguments: [false, true])
    func `Instant Back checks the edit policy and the current script rule`(signIn: Bool) async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: document)
        defer { engine.close() }
        if signIn { engine.status.finishAuthentication = { _ in false } }
        let policy = ScriptPolicy()
        engine.status.scripts = policy
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        if signIn {
            #expect(view.configuration.userContentController.userScripts.isEmpty)
        }
        let hidden = try await view.evaluateJavaScript(
            """
            typeof globalThis[Symbol.for('Plume.edited')] === 'undefined' &&
            typeof globalThis[Symbol.for('Plume.takeClick')] === 'undefined'
            """, in: nil, contentWorld: .page)
        #expect(hidden as? Bool == true)
        let item = try #require(view.backForwardList.currentItem)
        let synthetic = """
            document.querySelector('input').dispatchEvent(new Event('input', { bubbles: true }));
            document.querySelector('input').dispatchEvent(new Event('change', { bubbles: true }));
            """
        _ = try await view.evaluateJavaScript(synthetic, in: nil, contentWorld: .page)
        let allowed = await engine.webView(view, shouldGoTo: item, willUseInstantBack: true)
        #expect(allowed == !signIn)
        _ = try await view.evaluateJavaScript("document.body.replaceChildren()", in: nil, contentWorld: .defaultClient)
        #expect(await engine.webView(view, shouldGoTo: item, willUseInstantBack: true))
        policy.set("birds.example", allow: false)
        await policy.flush()
        #expect(await !engine.webView(view, shouldGoTo: item, willUseInstantBack: true))
        #expect(await engine.webView(view, shouldGoTo: item, willUseInstantBack: false))
    }

    @Test func `An allowed request cannot display a simulated blocked response`() async throws {
        let start = try #require(URL(string: "https://nest.example/"))
        let final = try #require(URL(string: "https://birds.example/"))
        let response = try #require(
            HTTPURLResponse(
                url: final, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/html"]))
        let address = try #require(WebAddress(start))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: document)
        defer { engine.close() }
        engine.status.scripts = ScriptPolicy(read: { ["birds.example"] })
        var outcome: Bool?
        let view = try #require(engine.open { outcome = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(8)
        while outcome == nil && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(outcome == true)
        try #require(engine.status.runningScripts)
        // WebKit's simulated loads skip response policy, so supply the final response directly.
        #expect(engine.responsePolicy(response, main: false, displayable: true) == .cancel)
        #expect(!engine.status.failed)
        #expect(engine.responsePolicy(response, main: true, displayable: true) == .cancel)
        #expect(engine.status.failed)
        #expect(view.url == start)
    }

    @Test func `An embedded document needs both sites and a running parent`() async throws {
        let url = try #require(URL(string: "https://nest.example/"))
        let top = try #require(WebAddress(url))
        let parent = PageLocation.web(top, secure: true)
        let child = try #require(URL(string: "https://widget.example/"))
        let rules = ScriptPolicy()
        func permits(_ url: URL?, running: Bool = true) -> Bool {
            ScriptPolicy.allowsFrame(url, parent: parent, running: running, using: rules)
        }
        #expect(!permits(child))
        await rules.prepare()
        #expect(permits(child))
        #expect(permits(top.url))
        #expect(!permits(child, running: false))
        #expect(!permits(URL(string: "about:blank")))
        #expect(!permits(URL(string: "http://widget.example/")))
        #expect(!ScriptPolicy.allowsFrame(child, parent: .local, running: true, using: rules))
        #expect(!ScriptPolicy.allowsFrame(child, parent: parent, running: true, using: nil))
        let revision = rules.frameRevision
        rules.set("widget.example", allow: false)
        #expect(!permits(child))
        await rules.flush()
        #expect(!permits(child))
        #expect(rules.frameRevision != revision)
        #expect(permits(top.url))
        rules.set("nest.example", allow: false)
        await rules.flush()
        #expect(!permits(URL(string: "https://another.example/")))
    }

    @Test func `A redirect cannot inherit a different site policy`() async throws {
        let rules = ScriptPolicy(read: { ["birds.example:443"] })
        let first = try #require(URL(string: "https://nest.example/"))
        let blocked = try #require(URL(string: "https://birds.example/"))
        let other = try #require(URL(string: "https://birds.example:8443/"))
        #expect(!ScriptPolicy.allows(first, using: rules))
        await rules.prepare()
        let allowed = ScriptPolicy.allows(first, using: rules)
        #expect(allowed)
        #expect(!ScriptPolicy.accepts(blocked, using: rules, enabled: allowed))
        #expect(!ScriptPolicy.accepts(first, using: rules, enabled: false))
        #expect(ScriptPolicy.accepts(other, using: rules, enabled: allowed))
        #expect(!ScriptPolicy.allows(blocked, using: rules))
        #expect(!ScriptPolicy.allows(first, using: nil))
        #expect(!ScriptPolicy.allows(URL(string: "about:blank"), using: rules))
        #expect(!ScriptPolicy.allows(URL(string: "http://birds.example"), using: rules))
        rules.set("nest.example", allow: false)
        await rules.flush()
        #expect(!ScriptPolicy.accepts(first, using: rules, enabled: allowed))
        #expect(!rules.canResume("nest.example"))
        #expect(rules.canResume("birds.example"))
    }
}
