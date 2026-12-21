import Foundation
import Synchronization
import Testing
import WebKit
@testable import Plume

/// Exercises the local wire protocol and isolated approval without a website or persistent session.
@MainActor struct BrowserAssistantTests {
    @Test(arguments: [
        "file:///tmp/page", "javascript:void(0)", "http://birds.example", "https://guest@example.com/",
        "https://127.0.0.1", "https://[::1]/", "https://localhost", "https://birds.local/",
        "https://birds.example/login", "https://birds.example/?token=abc", "https://birds.internal/",
        "https://birds.example:8080/", "https://birds.example/\n", "https://0x7f000001",
        "https://birds.example/" + String(repeating: "a", count: 1024),
    ])
    func rejectedAddresses(url: String) {
        #expect(BrowserTool.open.action(["url": url]) == nil)
    }

    @Test func untrustedNames() {
        #expect(BrowserTool.family("codex-mcp-client") == "Codex")
        for name in [nil, "Codex\n", "Claude\u{202e}", "Claude-signed", String(repeating: "a", count: 1024)] {
            #expect(BrowserTool.family(name) == "")
        }
    }

    @Test func malformedArguments() {
        #expect(BrowserTool.open.action(["url": false]) == nil)
        #expect(BrowserTool.read.action(["space": "another"]) == nil)
        #expect(BrowserTool.find.action(["text": "\u{202e}override"]) == nil)
        #expect(BrowserTool.find.action(["text": "  "]) == nil)
        #expect(BrowserTool.find.action(["text": "birds"])?.detail == "birds")
        #expect(BrowserTool.open.action(["url": "https://birds.example/", "tab": 1]) == nil)
        #expect(BrowserTool.open.action(["url": "https://birds.example/", "sessionScripts": true]) == nil)
        #expect(BrowserTool.scripts.action(["session": true]) == nil)
    }

    @Test(arguments: [true, false])
    func discoveryAndDenial(handshake: Bool) async throws {
        let replies = Mutex<[Data]>([])
        let server = AssistantProtocol(
            connected: { family in
                #expect(family == "Claude")
            },
            perform: { action in
                #expect(action.client == "Claude")
                return nil
            }, write: { line in replies.withLock { $0.append(line) } })
        let info = ["name": "claude-code", "version": "1"]
        let meta: [String: Any] =
            handshake
            ? [:]
            : [
                "io.modelcontextprotocol/clientInfo": info, "io.modelcontextprotocol/clientCapabilities": [:],
                "io.modelcontextprotocol/protocolVersion": "2026-07-28",
            ]
        func frame(_ method: String, _ params: [String: Any], id: Int? = nil) throws -> Data {
            var request: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
            request["id"] = id
            return try JSONSerialization.data(withJSONObject: request)
        }
        func result(_ index: Int) throws -> [String: Any] {
            let lines = replies.withLock { $0 }
            let line = try #require(lines.dropFirst(index).first)
            #expect(line.last == 10)
            let json = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
            #expect(json["id"] as? Int == index + 1)
            return try #require(json["result"] as? [String: Any])
        }
        if handshake {
            await server.receive(
                try frame(
                    "initialize",
                    [
                        "clientInfo": info, "capabilities": [:],
                        "protocolVersion": "2025-11-25",
                    ], id: 1))
            await server.receive(try frame("notifications/initialized", [:]))
            #expect(try result(0)["protocolVersion"] as? String == "2025-11-25")
        } else {
            await server.receive(try frame("server/discover", ["_meta": meta], id: 1))
            #expect(try (result(0)["supportedVersions"] as? [String])?.first == "2026-07-28")
        }
        let instructions = try #require(result(0)["instructions"] as? String)
        #expect(instructions.contains("JavaScript requires WebKit"))
        await server.receive(try frame("tools/list", ["_meta": meta], id: 2))
        let tools = try #require(result(1)["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == BrowserTool.allCases.map(\.rawValue))
        let scripts = try #require(tools.first { $0["name"] as? String == "enable_site_scripts" })
        #expect((scripts["description"] as? String)?.contains("WebKit only") == true)
        await server.receive(
            try frame(
                "tools/call",
                [
                    "_meta": meta, "name": "open_page",
                    "arguments": ["url": "https://birds.example/"],
                ], id: 3))
        let deadline = ContinuousClock.now + .seconds(2)
        while replies.withLock({ $0.count }) < 3 && .now < deadline { await Task.yield() }
        let denial = try result(2)
        #expect(denial["isError"] as? Bool == true)
        #expect(!String(describing: denial).contains("birds.example"))
        await server.close()
    }

    @Test func anonymousDiscovery() async throws {
        let replies = Mutex<[Data]>([])
        let server = AssistantProtocol(
            connected: { #expect($0.isEmpty) },
            perform: { _ in
                Issue.record("Unexpected invocation"); return nil
            },
            write: { line in replies.withLock { $0.append(line) } })
        let request = """
            {"jsonrpc":"2.0","id":"anon","method":"server/discover","params":{"_meta":{
             "io.modelcontextprotocol/protocolVersion":"2026-07-28",
             "io.modelcontextprotocol/clientCapabilities":{}}}}
            """
        await server.receive(Data(request.utf8))
        let line = try #require(replies.withLock { $0.first })
        let json = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        let result = try #require(json["result"] as? [String: Any])
        #expect(result["_meta"] != nil)
        await server.close()
    }

    @Test func malformedMessages() async throws {
        let replies = Mutex<[Data]>([])
        let server = AssistantProtocol(
            connected: { _ in Issue.record("Unexpected connection") },
            perform: { _ in
                Issue.record("Unexpected invocation"); return nil
            },
            write: { line in replies.withLock { $0.append(line) } })
        for frame in [
            "{", "[]", String(repeating: "a", count: 32769),
            #"{"jsonrpc":"2.0","method":"ping","id":false}"#,
            #"{"jsonrpc":"2.0","method":"tools/call","id":1,"params":{"name":"read_page"}}"#,
            #"{"jsonrpc":"2.0","method":"initialize","id":2,"params":{}}"#,
            #"{"jsonrpc":"2.0","method":"server/discover","id":3,"params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"future"}}}"#,
        ] { await server.receive(Data(frame.utf8)) }
        let lines = replies.withLock { $0 }
        #expect(lines.count == 7)
        for line in lines {
            let response = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
            #expect(response["error"] != nil)
            #expect(response["result"] == nil)
        }
        await server.close()
    }

    @Test func automationBoundaries() async throws {
        let session = BrowserAssistant(proxy: ProxyController(), authorized: { true })
        let request = try #require(BrowserTool.open.action(["url": "https://birds.example/"]))
        let result = Task { await session.perform(request) }
        defer { result.cancel(); session.stop() }
        let deadline = ContinuousClock.now + .seconds(2)
        while session.review == nil && .now < deadline { await Task.yield() }
        let item = try #require(session.review)
        session.answer(item.id, allow: true, options: .init(automatic: true))
        #expect(await result.value != nil)
        #expect(session.automatic)
        #expect(!session.sessionScripts)
        // An unattached page is never visible enough for unattended reading.
        #expect(await session.perform(.init(tool: .read)) == nil)
        var prompted = false
        session.propose = { _ in
            prompted = true; return false
        }
        let create = try #require(BrowserTool.create.action(["space": "Aviary"]))
        #expect(await session.perform(create) == nil)
        #expect(prompted)
        session.askEveryTime()
        #expect(!session.automatic)
        #expect(BrowserTool.scroll.action(["direction": "eval"]) == nil)
        #expect(BrowserTool.engine.action(["engine": "external"]) == nil)
        #expect(BrowserTool.proxy.action(["name": "A", "endpoint": "https://user@example.com:443"]) == nil)
        #expect(BrowserTool.edit.action(["space": "A", "newName": "A\nB"]) == nil)
    }

    @Test(arguments: ["deny", "allow", "automatic", "cancel", "stop", "expire", "revoke"])
    func oneUseApproval(outcome: String) async throws {
        var enabled = true
        let session = BrowserAssistant(
            proxy: ProxyController(), lifetime: outcome == "expire" ? .milliseconds(300) : .seconds(5),
            authorized: { enabled })
        let other = BrowserAssistant(proxy: ProxyController(), authorized: { true })
        let request = try #require(BrowserTool.open.action(["url": "https://birds.example/"]))
        let result = Task { await session.perform(request) }
        defer { result.cancel(); session.stop(); other.stop() }
        let deadline = ContinuousClock.now + .seconds(2)
        while session.review == nil && .now < deadline { await Task.yield() }
        let item = try #require(session.review)
        #expect(item.offersSessionScripts)
        let automatic = outcome == "automatic"
        let accepted = outcome == "allow" || automatic
        let options = BrowserAssistant.Options(automatic: automatic, sessionScripts: true)
        other.answer(item.id, allow: true, options: options)
        session.answer(UUID(), allow: true, options: options)
        #expect(session.review?.id == item.id)
        #expect(await session.perform(request) == nil)
        switch outcome {
        case "expire": break
        case "cancel": result.cancel()
        case "stop": session.stop()
        case "revoke":
            enabled = false
            session.answer(item.id, allow: true, options: options)
        default: session.answer(item.id, allow: accepted, options: options)
        }
        let value = await result.value
        if outcome == "revoke" { #expect(session.stopped) }
        session.answer(item.id, allow: true)
        #expect((value != nil) == accepted)
        #expect(session.review == nil)
        #expect((session.browser != nil) == accepted)
        #expect(session.sessionScripts == automatic)
        #expect(session.automatic == automatic)
        #expect(!other.sessionScripts)
        #expect(other.browser == nil)
        #expect(await session.perform(.init(tool: .read)) == nil)
        if automatic {
            #expect(await session.perform(.init(tool: .status, client: "Claude")) == nil)
            #expect(session.stopped)
        }
        session.stop()
        #expect(!session.sessionScripts)
        #expect(await session.perform(request) == nil)
    }

    @Test func replacementInvalidatesConsent() async throws {
        let session = BrowserAssistant(proxy: ProxyController(), authorized: { true })
        defer { session.stop() }
        let request = try #require(BrowserTool.open.action(["url": "https://birds.example/"]))
        for replace in [false, true] {
            let result = Task { await session.perform(request) }
            defer { result.cancel() }
            let deadline = ContinuousClock.now + .seconds(2)
            while session.review == nil && .now < deadline { await Task.yield() }
            let item = try #require(session.review)
            if replace {
                let browser = try #require(session.browser)
                browser.navigation.replacedDocument()
            }
            session.answer(item.id, allow: true, options: .init(sessionScripts: replace))
            #expect((await result.value == nil) == replace)
            #expect(!session.sessionScripts)
        }
    }

    @Test(arguments: [false, true])
    func refusesUntrustedResponses(sessionScripts: Bool) throws {
        let page = WebKitPage(assistant: true)
        if sessionScripts { page.assistantScriptGrant = .session }
        for target in ["http://birds.example/", "https://127.0.0.1/", "https://birds.example/checkout"] {
            let url = try #require(URL(string: target))
            let response = URLResponse(url: url, mimeType: "text/html", expectedContentLength: 0, textEncodingName: nil)
            #expect(page.responsePolicy(response, main: true, displayable: true) == .cancel)
        }
    }

    /// A script-dependent offline page should retain its document and layout at a larger scale.
    @Test(arguments: ["off", "site", "other", "session"])
    func siteGrantAndZoom(grant: String) async throws {
        let site = try #require(AddressInput.destination("birds.example"))
        let html = """
            <title>Placeholder</title><h1>Birds</h1>
            <script>
              document.title = 'Ready';
              const width = innerWidth;
              addEventListener('resize', () => { if (width !== innerWidth) document.title = 'Reflowed'; });
            </script>
            """
        let engine = WebKitPage(restoration: PageRestoration(address: site), assistant: true, simulated: html)
        defer { engine.close() }
        switch grant {
        case "session": engine.assistantScriptGrant = .session
        case "site": engine.assistantScriptGrant = .site(site.authority)
        case "other": engine.assistantScriptGrant = .site("other.example")
        default: break
        }
        var loaded: Bool?
        let view = try #require(engine.open { loaded = $0 } as? WKWebView)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 500)
        // WebKit can deliver the title after navigation finishes. Both signals belong to the same load.
        func waitForPage(title: String) async throws {
            let deadline = ContinuousClock.now + .seconds(8)
            while loaded != false && (loaded == nil || view.title != title) && .now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(loaded == true)
            try #require(view.title == title)
        }

        let title = grant == "site" || grant == "session" ? "Ready" : "Placeholder"
        try await waitForPage(title: title)
        #expect(!view.configuration.websiteDataStore.isPersistent)
        #expect(!view.configuration.preferences.isElementFullscreenEnabled)
        let identity = engine.status.searchIdentity
        engine.status.changeZoom?(1)
        #expect(view.pageZoom == 1)
        #expect(view.magnification > 1)
        #expect(await DocumentExcerpt.read(.headings, from: view) == "Birds")
        #expect(view.title == title)
        #expect(engine.status.searchIdentity == identity)
        engine.status.changeZoom?(0)
        #expect(view.magnification == 1)

        // Only a session grant may run the next site's own script.
        let next = try #require(AddressInput.destination("second.example/"))
        loaded = nil
        view.loadSimulatedRequest(
            URLRequest(url: next.url), responseHTML: "<title>Blocked</title><script>document.title='Allowed'</script>")
        try await waitForPage(title: grant == "session" ? "Allowed" : "Blocked")
        try #require(view.url == next.url)
        #expect(engine.status.runningScripts == (grant == "session"))
    }

    @Test func reviewedTextExcludesControlsAndPrivateLinks() async throws {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
        view.loadHTMLString(
            """
            <h1>Birds</h1><p>Feathers</p><form><p>Private</p><input value="hidden"></form>
            <p hidden>Secret</p><p contenteditable>Draft</p>
            <a href="https://birds.example/guide?q=secret#part">Guide</a>
            <a href="https://localhost/">Local</a>
            <a href="https://birds.example/login">Account</a><a href="file:///tmp/test">File</a>
            """, baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await DocumentExcerpt.read(.prose, from: view) == "Birds\nFeathers")
        #expect(await DocumentExcerpt.read(.headings, from: view) == "Birds")
        #expect(await DocumentExcerpt.read(.links, from: view) == "https://birds.example/guide")
        #expect(await DocumentExcerpt.read(.outline, from: view) == "h1 Birds\np Feathers")
        #expect(await DocumentExcerpt.read(.reveal, value: "feathers", from: view) == "Revealed")
        #expect(await DocumentExcerpt.read(.reveal, value: "Private", from: view) == nil)
        #expect(await DocumentExcerpt.read(.scroll, value: "bottom", from: view) == "Scrolled")
        #expect(await DocumentExcerpt.read(.scroll, value: "other", from: view) == nil)
        view.loadHTMLString("<p>Personal</p><input type=password>", baseURL: nil)
        let timeout = ContinuousClock.now + .seconds(5)
        while view.isLoading && .now < timeout { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await DocumentExcerpt.read(.prose, from: view) == nil)
    }
}
