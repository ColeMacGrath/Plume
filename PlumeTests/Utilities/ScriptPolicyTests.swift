import Foundation
import Testing
import WebKit

@testable import Plume

/// Exercises real page scripts with local responses and isolated observations.
@MainActor struct ScriptPolicyTests {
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

    @Test(arguments: ["ordinary", "blocked", "private", "local", "unavailable"])
    func `Restoration applies the destination rule before page code executes`(mode: String) async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let state = PageRestoration(address: mode == "local" ? nil : address)
        let engine = WebKitPage(restoration: state, simulated: document) { view, _ in
            view.loadHTMLString(document, baseURL: nil)
        }
        defer { engine.close() }
        if mode != "private" {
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
        try #require(title as? String == (mode == "ordinary" ? "Ready" : "Blocked"))
        #expect(engine.status.runningScripts == (mode == "ordinary"))
        let isolated = try await view.evaluateJavaScript("typeof privateDraft", in: nil, contentWorld: .defaultClient)
        #expect(isolated as? String == "undefined")
        if mode == "ordinary" {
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

    @Test func `Instant Back requires leave consent and a current rule`() async throws {
        let url = try #require(URL(string: "https://birds.example/"))
        let address = try #require(WebAddress(url))
        let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: document)
        defer { engine.close() }
        let policy = ScriptPolicy()
        engine.status.scripts = policy
        var ready = false
        let view = try #require(engine.open { ready = $0 } as? WKWebView)
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready)
        let item = try #require(view.backForwardList.currentItem)
        // The detached form cannot present a leave question.
        #expect(await !engine.webView(view, shouldGoTo: item, willUseInstantBack: true))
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
        #expect(engine.responsePolicy(response, main: true, displayable: true) == .cancel)
        #expect(engine.status.failed)
        #expect(view.url == start)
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
