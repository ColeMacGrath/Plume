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
                return true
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
            await server.flush()
            #expect(try result(0)["protocolVersion"] as? String == "2025-11-25")
        } else {
            await server.receive(try frame("server/discover", ["_meta": meta], id: 1))
            await server.flush()
            #expect(try (result(0)["supportedVersions"] as? [String])?.first == "2026-07-28")
        }
        let instructions = try #require(result(0)["instructions"] as? String)
        #expect(instructions.contains("JavaScript requires WebKit"))
        await server.receive(try frame("tools/list", ["_meta": meta], id: 2))
        await server.flush()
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
            connected: {
                #expect($0.isEmpty)
                return true
            },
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
        await server.flush()
        let line = try #require(replies.withLock { $0.first })
        let json = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
        let result = try #require(json["result"] as? [String: Any])
        #expect(result["_meta"] != nil)
        await server.close()
    }

    @Test func malformedMessages() async throws {
        let replies = Mutex<[Data]>([])
        let server = AssistantProtocol(
            connected: { _ in
                Issue.record("Unexpected connection")
                return true
            },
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
        await server.flush()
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

    /// Loads offline HTML without website scripts, like the assistant’s own pages.
    private func document(_ html: String, height: CGFloat = 370) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 600, height: height), configuration: config)
        view.loadHTMLString("<!doctype html><meta charset=utf-8>" + html, baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!view.isLoading)
        return view
    }

    @Test("Only the lines on screen are shared, even from one long paragraph")
    func visibleLines() async throws {
        let filler = String(repeating: "Feathers keep a bird warm and dry. ", count: 160)
        let view = try await document("<p>Opening words. \(filler)Closing secret.</p><p>Next paragraph</p>")
        let text = try #require(await DocumentExcerpt.read(.prose, from: view))
        #expect(text.hasPrefix("Opening words. Feathers keep"))
        #expect(!text.contains("Closing secret"))
        #expect(!text.contains("Next paragraph"))
        #expect(text.count < filler.count / 2)

        #expect(await DocumentExcerpt.read(.scroll, value: "bottom", from: view) == "Scrolled")
        let end = try #require(await DocumentExcerpt.read(.prose, from: view))
        #expect(end.contains("Closing secret.\nNext paragraph"))
        #expect(!end.contains("Opening words"))

        // A magnified page shows fewer lines, so it shares fewer.
        #expect(await DocumentExcerpt.read(.scroll, value: "top", from: view) == "Scrolled")
        view.setMagnification(3, centeredAt: .zero)
        try await Task.sleep(for: .milliseconds(300))
        let magnified = try #require(await DocumentExcerpt.read(.prose, from: view))
        #expect(magnified.count < text.count / 2)
    }

    @Test(
        "Words that the page hides from the person stay out",
        arguments: [
            "<p style='opacity:.01'>SECRET</p>", "<div style='opacity:.02'><p>SECRET</p></div>",
            "<p style='filter:opacity(0)'>SECRET</p>", "<p style='color:rgba(0,0,0,.01)'>SECRET</p>",
            "<p style='color:white;background:white'>SECRET</p>", "<p style='color:#fefefe'>SECRET</p>",
            "<p style='color:color(srgb 1 1 1)'>SECRET</p>",
            "<p style='-webkit-text-fill-color:transparent'>SECRET</p>",
            "<div style='height:0;overflow:hidden'><p>SECRET</p></div>",
            "<div style='width:1px;height:1px;overflow:hidden'><p>SECRET</p></div>",
            "<p style='text-indent:-9999px'>SECRET</p>", "<p style='font-size:2px'>SECRET</p>",
            "<div style='clip-path:inset(50%)'><p>SECRET</p></div>",
            "<div style='position:relative'><p>SECRET</p><b style='position:absolute;inset:0;background:navy'></b></div>",
        ])
    func hiddenWords(html: String) async throws {
        let view = try await document("<p>Shown</p>" + html)
        #expect(await DocumentExcerpt.read(.prose, from: view) == "Shown")
        #expect(await DocumentExcerpt.read(.outline, from: view) == "p Shown")
        #expect(await DocumentExcerpt.read(.reveal, value: "secret", from: view) == nil)
    }

    @Test(
        "Ordinary designs keep their words",
        arguments: [
            "<p style='opacity:.6'>Quiet</p>", "<body style='background:#111;color:#eee'><p>Quiet</p>",
            "<p style='background:navy;color:white'>Quiet</p>",
            "<div style='background:linear-gradient(navy,teal);color:white'><p>Quiet</p></div>",
            "<h1 style='background:linear-gradient(red,blue);-webkit-background-clip:text;color:transparent'>Quiet</h1>",
            "<div style='position:relative'><p>Quiet</p><a href='/' style='position:absolute;inset:0'></a></div>",
            "<div style='overflow:hidden;border-radius:8px'><p>Quiet</p></div>",
            "<html style='height:100%'><body style='height:100%;overflow-x:hidden'><p>Quiet</p>",
        ])
    func ordinaryDesigns(html: String) async throws {
        #expect(await DocumentExcerpt.read(.prose, from: try await document(html)) == "Quiet")
    }

    @Test(
        "A password field inside a component stops every read",
        arguments: ["open", "closed"])
    func sensitiveComponents(mode: String) async throws {
        let view = try await document(
            """
            <p>Balance</p><div><template shadowrootmode="\(mode)"><section><template shadowrootmode="\(mode)">
            <input type="password"></template></section></template></div>
            """)
        if #available(macOS 27, *) {
            #expect(await DocumentExcerpt.read(.prose, from: view) == nil)
        } else if mode == "open" {
            #expect(await DocumentExcerpt.read(.prose, from: view) == nil)
        }
    }

    @Test("Text below the screen is found before anything moves, then shown")
    func locateThenReveal() async throws {
        let view = try await document("<p>Top</p><div style='height:3000px'></div><p>Far feathers</p>")
        #expect(await DocumentExcerpt.read(.locate, value: "FEATHERS", from: view) == "Found")
        #expect(try await view.evaluateJavaScript("scrollY") as? Double == 0)
        #expect(await DocumentExcerpt.read(.locate, value: "beak", from: view) == "None")
        #expect(await DocumentExcerpt.read(.reveal, value: "feathers", from: view) == "Revealed")
        #expect(try #require(try await view.evaluateJavaScript("scrollY") as? Double) > 1000)
        #expect(await DocumentExcerpt.read(.prose, from: view) == "Far feathers")
    }

    @Test(
        "Encoded sign-in addresses and private names stay closed",
        arguments: [
            "https://birds.example/%256cogin", "https://birds.example/%25256cogin",
            "https://birds.example/%2525256cogin",
            "https://nas.localdomain/", "https://wiki.corp/", "https://wiki.intranet/", "https://wiki.private/",
        ])
    func encodedAddresses(url: String) {
        #expect(BrowserTool.open.action(["url": url]) == nil)
    }

    @Test("Pause starts over with empty website data")
    func pauseForgets() async throws {
        let session = BrowserAssistant(proxy: ProxyController(), authorized: { true })
        defer { session.stop() }
        func open(_ address: String) async throws -> WebKitStorage {
            let request = try #require(BrowserTool.open.action(["url": address]))
            let result = Task { await session.perform(request) }
            let deadline = ContinuousClock.now + .seconds(2)
            while session.review == nil && .now < deadline { await Task.yield() }
            session.answer(try #require(session.review).id, allow: true)
            #expect(await result.value != nil)
            return session.storage
        }
        let first = try await open("https://birds.example/")
        #expect(try await open("https://birds.example/two") === first)
        session.askEveryTime()
        let next = try await open("https://birds.example/")
        #expect(next !== first)
    }

    @Test("A client that changes its name is disconnected")
    func changedClient() async throws {
        let replies = Mutex<[Data]>([])
        let names = Mutex<[String]>([])
        let server = AssistantProtocol(
            connected: { family in
                names.withLock { names in
                    if names.isEmpty || names.last == family { names.append(family); return true }
                    return false
                }
            }, perform: { _ in "done" }, write: { line in replies.withLock { $0.append(line) } })
        for (id, name) in ["claude-code", "claude-code", "codex", "claude-code"].enumerated() {
            let request = """
                {"jsonrpc":"2.0","id":\(id),"method":"tools/list","params":{"_meta":{
                "io.modelcontextprotocol/protocolVersion":"2026-07-28",
                "io.modelcontextprotocol/clientInfo":{"name":"\(name)","version":"1"},
                "io.modelcontextprotocol/clientCapabilities":{}}}}
                """
            await server.receive(Data(request.utf8))
            await server.flush()
        }
        #expect(replies.withLock { $0.count } == 2)
        #expect(names.withLock { $0 } == ["Claude", "Claude"])
    }

    /// A client that keeps the connection open without reading once held the whole session, even its Stop.
    @Test func `A client that stops reading can’t delay a stop`() async throws {
        let isStuck = Mutex(true)
        defer { isStuck.withLock { $0 = false } }
        let written = Mutex(0)
        let server = AssistantProtocol(
            connected: { _ in true }, perform: { _ in nil },
            write: { _ in
                written.withLock { $0 += 1 }
                while isStuck.withLock({ $0 }) { usleep(1000) }
            })
        let start = ContinuousClock.now
        for _ in 0..<3 { await server.receive(Data("[]".utf8)) }
        await server.flush(within: .milliseconds(50))
        await server.close()
        #expect(start.duration(to: .now) < .seconds(2))
        isStuck.withLock { $0 = false }
        try await Task.sleep(for: .milliseconds(50))
        #expect(written.withLock { $0 } == 1)
    }
}
