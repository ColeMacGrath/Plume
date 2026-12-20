import Foundation
import MCP
import Testing
import WebKit
@testable import Plume

/// Exercises the official SDK and isolated approval without a website or persistent session.
@MainActor struct BrowserAssistantTests {
    @Test(arguments: [
        "file:///tmp/page", "javascript:void(0)", "http://birds.example", "https://guest@example.com/",
        "https://127.0.0.1", "https://[::1]/", "https://localhost", "https://birds.local/",
        "https://birds.example/login", "https://birds.example/?token=abc", "https://birds.internal/",
        "https://birds.example:8080/", "https://birds.example/\n", "https://0x7f000001",
        "https://birds.example/" + String(repeating: "a", count: 1024),
    ])
    func rejectedAddresses(url: String) {
        #expect(BrowserTool.open.action(["url": .string(url)]) == nil)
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
    }

    @Test(arguments: [true, false])
    func discoveryAndDenial(handshake: Bool) async throws {
        let server = await BrowserTool.server { family in
            #expect(family == "Claude")
        } perform: { action in
            #expect(action.client == "Claude")
            return nil
        }
        let (clientPipe, serverPipe) = InMemoryTransport.makePair()
        try await server.start(transport: serverPipe)
        let client = Client(
            name: "claude-code", version: "1", configuration: .init(protocolMode: handshake ? .handshake : .automatic))
        try await client.connect(transport: clientPipe)
        let tools = try await client.listTools().tools
        #expect(tools.map(\.name) == BrowserTool.allCases.map(\.rawValue))
        let denial = try await client.callTool(name: "open_page", arguments: ["url": "https://birds.example/"])
        #expect(denial.isError)
        #expect(!String(describing: denial.content).contains("birds.example"))
        await client.disconnect()
        await server.stop()
    }

    @Test(arguments: ["deny", "allow", "cancel", "stop", "expire", "revoke"])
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
        other.answer(item.id, allow: true)
        session.answer(UUID(), allow: true)
        #expect(session.review?.id == item.id)
        #expect(await session.perform(request) == nil)
        switch outcome {
        case "expire": break
        case "cancel": result.cancel()
        case "stop": session.stop()
        case "revoke":
            enabled = false
            session.answer(item.id, allow: true)
        default: session.answer(item.id, allow: outcome == "allow")
        }
        let value = await result.value
        if outcome == "revoke" { #expect(session.stopped) }
        session.answer(item.id, allow: true)
        #expect((value != nil) == (outcome == "allow"))
        #expect(session.review == nil)
        #expect((session.browser != nil) == (outcome == "allow"))
        #expect(other.browser == nil)
        #expect(await session.perform(.init(tool: .read)) == nil)
        session.stop()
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
            session.answer(item.id, allow: true)
            #expect((await result.value == nil) == replace)
        }
    }

    @Test func refusesUntrustedResponses() throws {
        let page = WebKitPage(assistant: true)
        for target in ["http://birds.example/", "https://127.0.0.1/", "https://birds.example/checkout"] {
            let url = try #require(URL(string: target))
            let response = URLResponse(url: url, mimeType: "text/html", expectedContentLength: 0, textEncodingName: nil)
            #expect(page.responsePolicy(response, main: true, displayable: true) == .cancel)
        }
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
        view.loadHTMLString("<p>Personal</p><input type=password>", baseURL: nil)
        let timeout = ContinuousClock.now + .seconds(5)
        while view.isLoading && .now < timeout { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await DocumentExcerpt.read(.prose, from: view) == nil)
    }
}
