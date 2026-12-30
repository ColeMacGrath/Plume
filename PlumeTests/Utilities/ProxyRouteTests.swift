import Foundation
import JavaScriptCore
import Network
import Testing
import WebKit

@testable import Plume

/// One rule set must mean the same thing to the rule engine, WebKit's settings, its content rules and Chromium's script.
struct ProxyRouteTests {
    private let first = ProxyEndpoint(name: "First", host: "198.51.100.10", port: 9090)
    private let second = ProxyEndpoint(name: "Second", host: "198.51.100.20", port: 9090)

    // MARK: Addresses

    @Test(arguments: [
        "192.0.2.7", "::ffff:192.0.2.7", "::ffff:c000:207", "[::ffff:c000:207]", "64:ff9b::192.0.2.7",
        "64:ff9b::c000:207",
    ])
    func `An IPv4 range covers every spelling of its addresses`(host: String) throws {
        let range = try #require(IPRange("192.0.2.0/24"))
        #expect(range.contains(host: host))
        let mapped = try #require(IPRange("::ffff:192.0.2.0/120"))
        #expect(mapped.contains(host: host))
        #expect(mapped.canonical == "192.0.2.0/24")
    }

    @Test(arguments: ["127.0.0.0/8", "127.5.0.0/16", "127.9.9.9", "0.0.0.0/0", "::ffff:127.0.0.1", "::1", "::/0"])
    func `Any range that reaches this Mac counts as loopback`(range: String) throws {
        #expect(try #require(IPRange(range)).containsLoopback)
    }

    @Test
    func `Only loopback spellings count as this Mac`() {
        for host in [
            "localhost", "app.localhost", "127.0.0.1", "127.8.4.2", "::1", "::ffff:127.0.0.1", "::ffff:7f00:1",
        ] {
            #expect(ProxyEndpoint.isLoopbackHost(host))
        }
        // The NAT64 prefix leaves the Mac, whatever address it carries.
        for host in ["nas", "router", "64:ff9b::7f00:1", "128.0.0.1", "localhost.example"] {
            #expect(!ProxyEndpoint.isLoopbackHost(host))
        }
    }

    // MARK: Local names

    @Test(arguments: ["nas", "router", "printer.local"])
    func `Local names use the space proxy unless the person allows them`(host: String) throws {
        let space = UUID()
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first]
        rules.spaces[space] = SpaceProxyConfig(mode: .allTraffic, defaultEndpointID: first.id)
        #expect(
            ProxyRuleEngine(configuration: rules).decision(host: host, spaceID: space)
                == .proxy(first, source: .spaceAllTraffic))
        #expect(try route(host, rules, space) == "PROXY 198.51.100.10:9090")
        #expect(try route("127.0.0.1", rules, space) == "DIRECT")

        rules.spaces[space]?.allowsLocalNames = true
        #expect(ProxyRuleEngine(configuration: rules).decision(host: host, spaceID: space) == .direct)
        #expect(try route(host, rules, space) == "DIRECT")
        #expect(try route("site.example", rules, space) == "PROXY 198.51.100.10:9090")
    }

    @Test
    func `Settings saved before local names existed still load and keep them proxied`() throws {
        let saved = Data(#"{"mode":"allTraffic","rules":[],"bypassLocalhost":true}"#.utf8)
        let space = try JSONDecoder().decode(SpaceProxyConfig.self, from: saved)
        #expect(space.allowsLocalNames != true)
    }

    // MARK: Paths

    @Test
    func `A path sent through a proxy takes its whole website along`() throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first]
        rules.globalRules = [try rule("portal.example/admin", .proxy(first.id))]
        let engine = ProxyRuleEngine(configuration: rules)
        for address in ["https://portal.example/admin", "https://portal.example/", "https://a.portal.example/x"] {
            let url = try #require(URL(string: address))
            #expect(engine.decision(for: url, spaceID: nil).forcedEndpoint == first)
        }
        // Chromium hides the path of an encrypted address from the script.
        #expect(try route("portal.example", rules, nil) == "PROXY 198.51.100.10:9090")
        #expect(try route("other.example", rules, nil) == "DIRECT")
        let settings = ProxyNetworkConfig.configurations(engine: engine, spaceID: nil)
        #expect(settings.map(\.matchDomains) == [["portal.example"]])
        #expect(ProxyNetworkConfig.subresourceBlockListJSON(engine: engine, spaceID: nil) == nil)
    }

    @Test(arguments: [
        "https://portal.example/admin", "https://portal.example/%61dmin/x", "https://portal.example/AD%4DIN",
        "https://a.portal.example/v1/admin",
    ])
    func `A blocked path stays blocked however it is written`(address: String) throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first]
        rules.globalRules = [
            try rule("portal.example/admin", .block),
            // A longer rule must not reopen part of it.
            try rule("portal.example/admin/x/y/z", .proxy(first.id)),
        ]
        let url = try #require(URL(string: address))
        let engine = ProxyRuleEngine(configuration: rules)
        #expect(
            engine.decision(for: url, spaceID: nil) == .blocked(.explicitBlockRule("portal.example/admin")))
        let sibling = try #require(URL(string: "https://portal.example/public"))
        #expect(engine.decision(for: sibling, spaceID: nil).forcedEndpoint == first)
        let chromium = ChromiumProxyConfig.build(engine: engine, spaceID: nil)
        #expect(chromium.paths == [ChromiumPathRule(verdict: .block, host: "portal.example", path: "/admin")])
    }

    @Test
    func `A path rule for every website holds back unproxied hosts in Chromium`() throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first]
        rules.globalRules = [
            try rule("/secret", .proxy(first.id)), try rule("known.example", .direct),
        ]
        let engine = ProxyRuleEngine(configuration: rules)
        let config = ChromiumProxyConfig.build(
            engine: engine, spaceID: nil, promotedHosts: [first.id: ["opened.example"]])
        #expect(
            Set(config.paths) == [
                ChromiumPathRule(verdict: .needsRoute, host: "", path: "/secret"),
                ChromiumPathRule(verdict: .routed, host: "known.example", path: ""),
                ChromiumPathRule(verdict: .routed, host: "opened.example", path: ""),
            ])
        let script = ProxyPACGenerator.script(
            engine: engine, spaceID: nil, promotedHosts: [first.id: ["opened.example"]])
        #expect(try run(script, "opened.example") == "PROXY 198.51.100.10:9090")
        #expect(try run(script, "closed.example") == "DIRECT")
    }

    // MARK: Order

    @Test
    func `The most specific domain decides, whatever order the servers have`() throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first, second]
        rules.globalRules = [
            try rule("corp.example", .proxy(first.id)),
            try rule("api.corp.example", .proxy(second.id)),
            try rule("open.api.corp.example", .direct),
            try rule("deep.open.api.corp.example", .proxy(first.id)),
            try rule("closed.corp.example", .block),
        ]
        let settings = ProxyNetworkConfig.configurations(
            engine: ProxyRuleEngine(configuration: rules), spaceID: nil)
        for (host, expected) in [
            ("corp.example", "198.51.100.10"), ("x.corp.example", "198.51.100.10"),
            ("api.corp.example", "198.51.100.20"), ("x.api.corp.example", "198.51.100.20"),
            ("open.api.corp.example", nil), ("deep.open.api.corp.example", "198.51.100.10"),
            ("closed.corp.example", "127.0.0.1"), ("other.example", nil),
        ] as [(String, String?)] {
            #expect(server(for: host, in: settings) == expected, "\(host)")
            #expect(settings.allSatisfy { !$0.allowFailover })
            let script = try route(host, rules, nil)
            #expect(script == (expected.map { "PROXY \($0):\($0 == "127.0.0.1" ? 9 : 9090)" } ?? "DIRECT"), "\(host)")
        }
    }

    @Test
    func `A space can’t reopen a domain that a rule for all spaces covers`() throws {
        let space = UUID()
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first, second]
        rules.globalRules = [try rule("corp.example", .proxy(first.id))]
        rules.spaces[space] = SpaceProxyConfig(
            mode: .allTraffic, defaultEndpointID: second.id,
            rules: [
                try rule("api.corp.example", .direct), try rule("x.corp.example", .proxy(second.id)),
                try rule("free.example", .direct),
            ])
        let settings = ProxyNetworkConfig.configurations(
            engine: ProxyRuleEngine(configuration: rules), spaceID: space)
        for host in ["api.corp.example", "x.corp.example"] {
            #expect(server(for: host, in: settings) == "198.51.100.10")
            #expect(try route(host, rules, space) == "PROXY 198.51.100.10:9090")
        }
        #expect(server(for: "free.example", in: settings) == nil)
        #expect(server(for: "else.example", in: settings) == "198.51.100.20")
    }

    @Test
    func `An opened host never falls back to another server`() throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first, second]
        rules.globalRules = [
            try rule("192.0.2.0/24", .proxy(first.id)), try rule("192.0.2.5", .proxy(second.id)),
            try rule("app.*.example", .proxy(first.id)), try rule("in.app.corp.example", .proxy(second.id)),
        ]
        let settings = ProxyNetworkConfig.configurations(
            engine: ProxyRuleEngine(configuration: rules), spaceID: nil,
            promotedHosts: [first.id: ["192.0.2.5", "app.corp.example"]])
        #expect(server(for: "192.0.2.5", in: settings) == "198.51.100.10")
        #expect(server(for: "app.corp.example", in: settings) == "198.51.100.10")
        #expect(server(for: "in.app.corp.example", in: settings) == "198.51.100.20")
    }

    @Test(.timeLimit(.minutes(1))) @MainActor
    func `Full rule lists are ready without a noticeable pause`() async throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first, second]
        rules.globalRules = try (0..<ProxyConfigurationSet.maxGlobalRules).map {
            try rule("a\($0).b\($0 % 40).corp.example", .proxy($0.isMultiple(of: 2) ? first.id : second.id))
        }
        let engine = ProxyRuleEngine(configuration: rules)
        let clock = ContinuousClock()
        var settings: [ProxyConfiguration] = []
        let made = clock.measure { settings = ProxyNetworkConfig.configurations(engine: engine, spaceID: nil) }
        // WebKit needs a list only for rules that name no plain domain.
        rules.globalRules = try (0..<ProxyConfigurationSet.maxGlobalRules).map {
            try rule("a\($0).*.corp.example", .proxy($0.isMultiple(of: 2) ? first.id : second.id))
        }
        let patterns = ProxyRuleEngine(configuration: rules)
        var json: String?
        let written = clock.measure {
            json = ProxyNetworkConfig.subresourceBlockListJSON(engine: patterns, spaceID: nil)
        }
        let source = try #require(json)
        var compiled: [Duration] = []
        for _ in 0..<2 {
            let start = clock.now
            #expect(await StarterRules.isolated(source) != nil)
            compiled.append(start.duration(to: clock.now))
        }
        // The times count only when every rule is really there.
        for index in 0..<ProxyConfigurationSet.maxGlobalRules {
            let host = "a\(index).b\(index % 40).corp.example"
            let expected = index.isMultiple(of: 2) ? "198.51.100.10" : "198.51.100.20"
            #expect(server(for: host, in: settings) == expected)
        }
        #expect(source.components(separatedBy: "url-filter").count > ProxyConfigurationSet.maxGlobalRules)
        #expect(ProxyNetworkConfig.subresourceBlockListJSON(engine: engine, spaceID: nil) == nil)
        Attachment.record(
            "Settings \(made), WebKit rules \(written), compiled first \(compiled[0]), again \(compiled[1])",
            named: "Full rule lists")
        #expect(made < .milliseconds(250) && written < .milliseconds(250))
    }

    // MARK: WebKit content rules

    @Test @MainActor
    func `Content rules give the same answer as the rule engine`() async throws {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first]
        rules.globalRules = [
            try rule(".internal", .proxy(first.id)),
            try rule("192.0.2.64/26", .block),
            try rule("2001:db8:12::/48", .block),
            try rule("blocked.example", .block),
            try rule("open.blocked.example", .direct),
            try rule("portal.example/admin", .block),
        ]
        let engine = ProxyRuleEngine(configuration: rules)
        let json = try #require(
            ProxyNetworkConfig.subresourceBlockListJSON(
                engine: engine, spaceID: nil, promotedHosts: [first.id: ["api.internal.example"]]))
        let inside = "x.internal.example"
        let blocked = try await blockedImages(
            [
                "http://\(inside)/a", "http://user:pw@\(inside)/a",
                "http://api.internal.example:80@\(inside)/a", "http://192.0.2.64/a", "http://192.0.2.127/a",
                "http://[::ffff:192.0.2.100]/a", "http://[2001:db8:12::1]/a", "http://[2001:db8:12:4::9]/a",
                "http://sub.blocked.example/a", "http://portal.example/admin/a", "http://portal.example/%61dmin/a",
            ],
            allowed: [
                "http://api.internal.example/a", "http://192.0.2.63/a", "http://192.0.2.128/a",
                "http://[2001:db8:13::1]/a", "http://open.blocked.example/a", "http://portal.example/public/a",
                "http://other.example/a",
            ], json: json)
        #expect(blocked.isEmpty, "\(blocked)")
    }

    @Test @MainActor
    func `The kill switch leaves only this Mac reachable`() async throws {
        var rules = ProxyConfigurationSet()
        rules.manualKillSwitch = true
        let json = try #require(
            ProxyNetworkConfig.subresourceBlockListJSON(
                engine: ProxyRuleEngine(configuration: rules), spaceID: nil))
        let wrong = try await blockedImages(
            [
                "http://site.example/a", "http://localhost:80@example.com/a", "http://127.0.0.1:80@example.com/a",
                "http://localhost.example/a", "http://nas/a",
            ],
            allowed: ["http://localhost:8080/a", "http://127.0.0.1:8080/a", "http://127.1.2.3/a", "http://[::1]/a"],
            json: json)
        #expect(wrong.isEmpty, "\(wrong)")
    }

    // MARK: Helpers

    private func rule(_ pattern: String, _ action: ProxyRuleAction) throws -> ProxyRule {
        try #require(ProxyRule(rawPattern: pattern, action: action))
    }

    /// Finds the servers whose settings match a host. macOS 27.3 tries the next one after a refusal, so two are a leak.
    private func server(for host: String, in settings: [ProxyConfiguration]) -> String? {
        let servers = settings.filter { setting in
            let covers = { (domains: [String]) in domains.contains { ProxyRule.hostMatchesDomain(host, domain: $0) } }
            return (setting.matchDomains.isEmpty || covers(setting.matchDomains))
                && !covers(ProxyNetworkConfig.excludedDomains(of: setting))
        }.map { setting in
            let text = setting.debugDescription
            return ["198.51.100.10", "198.51.100.20", "127.0.0.1"].first { text.contains($0) } ?? text
        }
        return servers.isEmpty ? nil : servers.joined(separator: " then ")
    }

    private func route(_ host: String, _ rules: ProxyConfigurationSet, _ space: UUID?) throws -> String {
        try run(ProxyPACGenerator.script(engine: ProxyRuleEngine(configuration: rules), spaceID: space), host)
    }

    private func run(_ script: String, _ host: String) throws -> String {
        let context = try #require(JSContext())
        context.evaluateScript(
            """
            function dnsDomainIs(h, d) { return h.length >= d.length && h.substring(h.length - d.length) == d; }
            function shExpMatch(s, p) { return false; }
            """)
        context.evaluateScript(script)
        // Chromium removes the path of an encrypted address before it asks.
        return context.objectForKeyedSubscript("FindProxyForURL")?
            .call(withArguments: ["https://\(host)/", host])?.toString() ?? ""
    }

    /// Loads images under a rule list and returns every address with the wrong outcome.
    @MainActor
    private func blockedImages(_ blocked: [String], allowed: [String], json: String) async throws -> [String] {
        // The app compiles private rules the same way, in a folder that goes away with the test.
        let list = try #require(await StarterRules.isolated(json))
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.userContentController.add(list)
        // The handler answers inside the app, so nothing here can reach a network.
        let handler = CountingScheme()
        settings.setURLSchemeHandler(handler, forURLScheme: "fixture")
        let view = WKWebView(frame: .zero, configuration: settings)
        view.loadHTMLString("<html></html>", baseURL: URL(string: "fixture://page.fixture/"))
        try await settle { !view.isLoading }
        let urls = (blocked + allowed).enumerated().map { index, url in
            url.replacing("http://", with: "fixture://", maxReplacements: 1) + "?item=\(index)"
        }
        _ = try await view.callAsyncJavaScript(
            """
            await Promise.all(urls.map(url => new Promise(done => {
                const image = new Image();
                image.onerror = image.onload = done;
                image.src = url;
            })));
            """, arguments: ["urls": urls], contentWorld: .page)
        return (blocked + allowed).enumerated().compactMap { index, url in
            handler.items.contains("item=\(index)") == (index >= blocked.count) ? nil : url
        }
    }
}

/// Remembers which addresses a page was allowed to load.
@MainActor
private final class CountingScheme: NSObject, WKURLSchemeHandler {
    private(set) var items: Set<String> = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        if let query = task.request.url?.query() { items.insert(query) }
        task.didFailWithError(URLError(.resourceUnavailable))
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}
