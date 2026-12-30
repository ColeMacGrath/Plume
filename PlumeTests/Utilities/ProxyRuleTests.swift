import Foundation
import JavaScriptCore
import Testing
import WebKit

@testable import Plume

/// Verifies proxy endpoint validation, rule parsing, precedence, PAC generation, and Chromium configuration.
struct ProxyRuleTests {
    /// A removed server must never turn a rule for it into one for its neighbor.
    @Test func `A new rule keeps the server it names`() throws {
        let first = ProxyEndpoint(name: "First", scheme: .http, host: "127.0.0.1", port: 9090)
        let second = ProxyEndpoint(name: "Second", scheme: .http, host: "127.0.0.1", port: 9091)
        var draft = ProxyRuleDraft()
        #expect(!draft.isValid(among: [first, second]))
        draft.suggest(from: [])
        #expect(draft.action == .block)
        draft.suggest(from: [first, second])
        #expect(draft.action == .proxy(first.id) && draft.isValid(among: [first, second]))
        #expect(!draft.isValid(among: [second]))
        draft.choose(.proxy(second.id))
        draft.suggest(from: [first])
        #expect(draft.action == .proxy(second.id) && !draft.isValid(among: [first]))
        draft.choose(.direct)
        #expect(draft.isValid(among: []))
        // Text typed while the rules were being added stays.
        draft.patterns = "corp.example"
        draft.finish("birds.example")
        #expect(draft.patterns == "corp.example")
        draft.finish("corp.example")
        #expect(draft.patterns.isEmpty)
    }

    @Test(arguments: [
        "127.0.0.1:9090",
        "http://127.0.0.1:9090",
        "https://proxy.example:8443",
        "socks5://proxy.example:1080",
        "socks5h://[::1]:1080",
        "[2001:db8::1]:9090",
    ])
    func `Valid proxy endpoints parse cleanly`(input: String) throws {
        let parsed = try #require(ProxyEndpoint.parse(input))
        let endpoint = ProxyEndpoint(name: "Test", scheme: parsed.scheme, host: parsed.host, port: parsed.port)
        #expect(endpoint.isValid)
    }

    @Test(arguments: [
        "",
        "127.0.0.1",
        "127.0.0.1:0",
        "127.0.0.1:70000",
        "user:pass@127.0.0.1:9090",
        "http://user:pass@example.com:8080",
        "ftp://proxy.example:21",
        "javascript:alert(1):80",
        "127.0.0.1:9090/path",
        "127.0.0.1:9090?q=1",
        "0177.0.0.1:9090",
        "proxy.example:abc",
        "bad host:9090",
    ])
    func `Hostile or malformed proxy endpoints are rejected`(input: String) {
        #expect(ProxyEndpoint.parse(input) == nil)
    }

    @Test
    func `Display names strip control and direction override characters and bound length`() {
        let hostile = "Work\u{202E}Proxy\n\t\u{0000}" + String(repeating: "a", count: 120)
        let endpoint = ProxyEndpoint(name: hostile, host: "127.0.0.1", port: 9090)
        #expect(endpoint.isValid)
        #expect(endpoint.name.utf8.count <= ProxyEndpoint.maxNameBytes)
        #expect(!endpoint.name.contains("\n"))
        #expect(!endpoint.name.contains("\u{202E}"))
    }

    @Test
    func `Domain rules match exact host and subdomains without partial suffix leaks`() throws {
        let proxyID = UUID()
        let rule = try #require(ProxyRule(rawPattern: "*.corp.example", action: .proxy(proxyID)))
        #expect(rule.pattern == "corp.example")
        #expect(rule.matches(host: "corp.example", path: "/"))
        #expect(rule.matches(host: "api.corp.example", path: "/"))
        #expect(rule.matches(host: "a.b.c.corp.example", path: "/"))
        #expect(!rule.matches(host: "mycorp.example", path: "/"))
        #expect(!rule.matches(host: "corp.example.other.test", path: "/"))
    }

    @Test
    func `Segment token rules match dot-bounded labels across TLDs`() throws {
        let proxyID = UUID()
        let rule = try #require(ProxyRule(rawPattern: ".internal", action: .proxy(proxyID)))
        #expect(rule.pattern == ".internal")
        #expect(rule.matches(host: "api.internal.example", path: "/"))
        #expect(rule.matches(host: "internal.example", path: "/"))
        #expect(rule.matches(host: "app.internal", path: "/"))
        #expect(!rule.matches(host: "myinternal.example", path: "/"))
        #expect(!rule.matches(host: "internalize.example", path: "/"))
    }

    @Test
    func `Host glob rules match wildcards in linear time without backtracking hangs`() throws {
        let proxyID = UUID()
        let glob = try #require(ProxyRule(rawPattern: "*-pa.example.com", action: .proxy(proxyID)))
        #expect(glob.kind == .hostGlob("*-pa.example.com"))
        #expect(glob.matches(host: "meet-pa.example.com", path: "/"))
        #expect(glob.matches(host: "a-b-pa.example.com", path: "/"))
        #expect(!glob.matches(host: "pa.example.com", path: "/"))
        #expect(!glob.matches(host: "meet-pb.example.com", path: "/"))

        // Adversarial glob backtracking check must finish immediately.
        let pathological = String(repeating: "a", count: 80) + "!"
        #expect(!ProxyRule.globMatches(pathological, pattern: "*a*a*a*a*a*a*b"))
    }

    @Test
    func `Subpath and git URL rules parse identically to proxyman-force conventions`() throws {
        let proxyID = UUID()
        let gitHTTPS = try #require(
            ProxyRule(rawPattern: "https://git.corp.example/org/repo.git", action: .proxy(proxyID)))
        #expect(gitHTTPS.kind == .domain("git.corp.example"))

        let gitSCP = try #require(ProxyRule(rawPattern: "git@example.com:team/project.git", action: .proxy(proxyID)))
        #expect(gitSCP.kind == .domain("example.com"))

        let hostPath = try #require(ProxyRule(rawPattern: "https://portal.example/admin/v1", action: .proxy(proxyID)))
        #expect(hostPath.matches(host: "portal.example", path: "/admin/v1/users"))
        #expect(hostPath.matches(host: "sub.portal.example", path: "/admin/v1"))
        #expect(!hostPath.matches(host: "portal.example", path: "/public"))

        let anyHostPath = try #require(ProxyRule(rawPattern: "/secret-api", action: .proxy(proxyID)))
        #expect(anyHostPath.matches(host: "any.example", path: "/v2/secret-api/items"))
        #expect(!anyHostPath.matches(host: "any.example", path: "/public"))
    }

    @Test
    func `Static IPv4 and IPv6 CIDR ranges match purely by bitmask with zero DNS`() throws {
        let v4 = try #require(IPRange("192.0.2.0/24"))
        #expect(v4.contains(host: "192.0.2.0"))
        #expect(v4.contains(host: "192.0.2.255"))
        #expect(!v4.contains(host: "192.0.3.0"))
        #expect(!v4.contains(host: "192.0.1.255"))
        #expect(!v4.contains(host: "example.com"))
        #expect(!v4.containsLoopback)

        let v6 = try #require(IPRange("2001:db8::/32"))
        #expect(v6.contains(host: "2001:db8::1"))
        #expect(v6.contains(host: "[2001:db8:abcd::42]"))
        #expect(!v6.contains(host: "2001:db9::1"))
        #expect(!v6.contains(host: "192.0.2.1"))
        #expect(!v6.containsLoopback)

        let loopbackV4 = try #require(IPRange("127.0.0.0/8"))
        #expect(loopbackV4.containsLoopback)
        let loopbackV6 = try #require(IPRange("::1/128"))
        #expect(loopbackV6.containsLoopback)
    }

    @Test
    func `Bulk parser handles arrays, comments, URLs, tokens, globs, and CIDRs`() {
        let input = """
            # Work domains and ranges
            ["corp.example", ".internal", "*-pa.example.com"]
            https://portal.example/admin, 192.0.2.0/24
            git@example.org:org/app.git ; 2001:db8::/32
            corp.example
            not valid!!!
            """
        let result = ProxyPatternParser.parseBulk(input)
        let patterns = result.accepted.map(\.pattern)
        #expect(patterns.contains("corp.example"))
        #expect(patterns.contains(".internal"))
        #expect(patterns.contains("*-pa.example.com"))
        #expect(patterns.contains("portal.example/admin"))
        #expect(patterns.contains("192.0.2.0/24"))
        #expect(patterns.contains("example.org"))
        #expect(patterns.contains("2001:db8:0:0:0:0:0:0/32"))
        #expect(patterns.count == 7)
        #expect(!result.rejected.isEmpty)
    }

    @Test
    func `Rule engine fails closed on lockout, manual kill switch, and missing proxy endpoints`() throws {
        let spaceA = UUID()
        let spaceB = UUID()
        let serverA = ProxyEndpoint(name: "Proxy A", host: "198.51.100.10", port: 9090)
        let serverB = ProxyEndpoint(name: "Proxy B", host: "198.51.100.20", port: 8080)
        let deletedID = UUID()

        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [serverA, serverB]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "global.example", action: .proxy(serverA.id))),
            try #require(ProxyRule(rawPattern: "broken.example", action: .proxy(deletedID))),
            try #require(ProxyRule(rawPattern: "blocked.example", action: .block)),
        ]
        cfg.spaces[spaceA] = SpaceProxyConfig(
            mode: .allTraffic,
            defaultEndpointID: serverB.id,
            rules: [
                // Space direct override must NEVER beat a global forced rule.
                try #require(ProxyRule(rawPattern: "global.example", action: .direct)),
                try #require(ProxyRule(rawPattern: "direct.example", action: .direct)),
            ],
            bypassLocalhost: true
        )
        cfg.spaces[spaceB] = SpaceProxyConfig(
            mode: .allTraffic,
            defaultEndpointID: deletedID,
            rules: [],
            bypassLocalhost: true
        )

        let engine = ProxyRuleEngine(configuration: cfg)

        // Global rule beats space direct override and also applies to private windows (spaceID == nil).
        #expect(
            engine.decision(host: "api.global.example", spaceID: spaceA)
                == .proxy(serverA, source: .globalRule("global.example")))
        #expect(
            engine.decision(host: "api.global.example", spaceID: nil)
                == .proxy(serverA, source: .globalRule("global.example")))

        // Broken endpoint reference fails closed, never falls back to direct.
        #expect(
            engine.decision(host: "broken.example", spaceID: spaceA) == .blocked(.missingEndpoint("broken.example")))
        #expect(
            engine.decision(host: "any.example", spaceID: spaceB) == .blocked(.missingEndpoint("Space default proxy")))

        // Explicit block rule blocks locally.
        #expect(
            engine.decision(host: "sub.blocked.example", spaceID: spaceA)
                == .blocked(.explicitBlockRule("blocked.example")))

        // Space A all-traffic routes unmatched hosts to server B, allows explicit space direct, bypasses localhost.
        #expect(engine.decision(host: "other.example", spaceID: spaceA) == .proxy(serverB, source: .spaceAllTraffic))
        #expect(engine.decision(host: "direct.example", spaceID: spaceA) == .direct)
        #expect(engine.decision(host: "localhost", spaceID: spaceA) == .direct)

        // A page targeting a saved server still follows the space's required route.
        #expect(engine.decision(host: "198.51.100.10", spaceID: spaceA) == .proxy(serverB, source: .spaceAllTraffic))

        // Manual kill switch blocks all non-local traffic everywhere.
        var panicCfg = cfg
        panicCfg.manualKillSwitch = true
        let panicEngine = ProxyRuleEngine(configuration: panicCfg)
        #expect(panicEngine.decision(host: "other.example", spaceID: nil) == .blocked(.manualKillSwitch))
        #expect(panicEngine.decision(host: "127.0.0.1", spaceID: nil) == .direct)

        // Storage lockout blocks even localhost.
        let lockedEngine = ProxyRuleEngine(configuration: cfg, lockedOut: true)
        #expect(lockedEngine.decision(host: "other.example", spaceID: spaceA) == .blocked(.storageUnavailable))
        #expect(lockedEngine.decision(host: "127.0.0.1", spaceID: spaceA) == .blocked(.storageUnavailable))
    }

    @Test
    func `Local intercept proxy applies only to non-forced traffic with failover and never touches forced rules`()
        throws
    {
        let remote = ProxyEndpoint(name: "Remote", host: "198.51.100.10", port: 9090)
        let local = ProxyEndpoint(name: "Local Debug", host: "127.0.0.1", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [remote, local]
        cfg.localInterceptEndpointID = local.id
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "forced.example", action: .proxy(remote.id)))
        ]

        let engine = ProxyRuleEngine(configuration: cfg)
        #expect(
            engine.decision(host: "app.forced.example", spaceID: nil)
                == .proxy(remote, source: .globalRule("forced.example")))
        #expect(engine.decision(host: "ordinary.example", spaceID: nil) == .localIntercept(local))
        #expect(engine.decision(host: "localhost", spaceID: nil) == .direct)

        let configs = ProxyNetworkConfig.configurations(engine: engine, spaceID: nil)
        #expect(configs.count == 2)
        #expect(configs[0].allowFailover == false)
        #expect(configs[0].matchDomains == ["forced.example"])
        #expect(configs[1].allowFailover == true)
        let excluded = ProxyNetworkConfig.excludedDomains(of: configs[1])
        #expect(excluded.contains("forced.example"))
        #expect(excluded.contains("localhost"))
    }

    @Test
    func `Generated zero-DNS PAC evaluates accurately in JavaScriptCore without any DNS function`() throws {
        let remote = ProxyEndpoint(name: "Remote", scheme: .http, host: "198.51.100.10", port: 9090)
        let socks = ProxyEndpoint(name: "SOCKS", scheme: .socks5, host: "198.51.100.20", port: 1080)
        let local = ProxyEndpoint(name: "Local", scheme: .http, host: "127.0.0.1", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [remote, socks, local]
        cfg.localInterceptEndpointID = local.id
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "corp.example", action: .proxy(remote.id))),
            try #require(ProxyRule(rawPattern: ".internal", action: .proxy(remote.id))),
            try #require(ProxyRule(rawPattern: "*-pa.example.com", action: .proxy(socks.id))),
            try #require(ProxyRule(rawPattern: "192.0.2.0/24", action: .proxy(remote.id))),
            try #require(ProxyRule(rawPattern: "2001:db8::/32", action: .proxy(remote.id))),
            try #require(ProxyRule(rawPattern: "portal.example/secret", action: .proxy(socks.id))),
        ]

        let engine = ProxyRuleEngine(configuration: cfg)
        let pac = ProxyPACGenerator.script(engine: engine, spaceID: nil)

        // Confirm zero DNS helper references exist anywhere in the generated PAC script.
        #expect(!pac.contains("dnsResolve"))
        #expect(!pac.contains("isResolvable"))
        #expect(!pac.contains("isInNet"))

        let context = try #require(JSContext())
        context.exceptionHandler = { _, exception in
            Issue.record("JavaScriptCore PAC exception: \(exception?.toString() ?? "unknown")")
        }
        // Provide standard PAC pure string helpers only — deliberately NO dnsResolve!
        context.evaluateScript(
            """
            function dnsDomainIs(h, d) { return h.length >= d.length && h.substring(h.length - d.length) == d; }
            function shExpMatch(s, p) {
                var r = "^" + p.replace(/[.+^${}()|[\\]\\\\]/g, "\\\\$&").replace(/\\*/g, ".*").replace(/\\?/g, ".") + "$";
                return new RegExp(r).test(s);
            }
            """)
        context.evaluateScript(pac)

        func eval(_ url: String, _ host: String) -> String {
            context.objectForKeyedSubscript("FindProxyForURL")?.call(withArguments: [url, host])?.toString() ?? ""
        }

        #expect(eval("https://corp.example/", "corp.example") == "PROXY 198.51.100.10:9090")
        #expect(eval("https://a.b.corp.example/x", "a.b.corp.example") == "PROXY 198.51.100.10:9090")
        #expect(eval("https://api.internal.example/", "api.internal.example") == "PROXY 198.51.100.10:9090")
        #expect(eval("https://meet-pa.example.com/", "meet-pa.example.com") == "SOCKS5 198.51.100.20:1080")
        #expect(eval("https://192.0.2.42/", "192.0.2.42") == "PROXY 198.51.100.10:9090")
        #expect(eval("https://[2001:db8::5]/", "2001:db8::5") == "PROXY 198.51.100.10:9090")
        #expect(eval("https://portal.example/secret/item", "portal.example") == "SOCKS5 198.51.100.20:1080")
        #expect(eval("https://ordinary.example/", "ordinary.example") == "PROXY 127.0.0.1:9090; DIRECT")
        #expect(eval("http://localhost:3000/", "localhost") == "DIRECT")
        #expect(eval("http://127.0.0.1:8080/", "127.0.0.1") == "DIRECT")
        #expect(eval("https://198.51.100.10:9090/", "198.51.100.10") == "PROXY 127.0.0.1:9090; DIRECT")

        // Verify Chromium preference descriptor locks down DoH, async DNS, WebRTC, and mandatory PAC.
        let chromium = ChromiumProxyConfig.build(engine: engine, spaceID: nil)
        #expect(chromium.mode == "pac_script")
        #expect(chromium.pacMandatory == true)
        #expect(chromium.dnsOverHTTPSMode == "off")
        #expect(chromium.builtInDNSClientEnabled == false)
        #expect(chromium.webRTCIPHandlingPolicy == "disable_non_proxied_udp")
        #expect(chromium.pacDataURL?.hasPrefix("data:application/x-ns-proxy-autoconfig;base64,") == true)
    }

    @Test @MainActor
    func `Generated WebKit subresource kill-switch rules compile cleanly in WKContentRuleListStore`() async throws {
        let server = ProxyEndpoint(name: "Corp", host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: ".internal", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "*-pa.example.com", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "192.0.2.0/24", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "2001:db8::/32", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "portal.example/admin", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "/secret", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: "blocked.example", action: .block)),
        ]
        let engine = ProxyRuleEngine(configuration: cfg)
        let before = Set(await WKContentRuleListStore.default().availableIdentifiers() ?? [])
        let json = try #require(
            ProxyNetworkConfig.subresourceBlockListJSON(
                engine: engine, spaceID: nil, promotedHosts: [server.id: ["api.internal.example"]]
            )
        )
        #expect(await StarterRules.isolated(json) != nil)

        // Also compile the full lockout rule list.
        let lockoutJSON = try #require(
            ProxyNetworkConfig.subresourceBlockListJSON(
                engine: ProxyRuleEngine(configuration: cfg, lockedOut: true), spaceID: nil
            )
        )
        #expect(await StarterRules.isolated(lockoutJSON) != nil)
        // The rules name private servers, so the shared store on disk never receives them.
        // Earlier versions of this test left a list there, so only a new one counts.
        let after = Set(await WKContentRuleListStore.default().availableIdentifiers() ?? [])
        #expect(after.subtracting(before).allSatisfy { $0.hasPrefix("plume.starter") })
        #expect(await StarterRules.isolated("not a list") == nil)
    }

    /// Every host once came again after every rule, so a hundred of each made ten thousand entries.
    @Test func `Rules for one proxy share the hosts it protects without weakening a block`() throws {
        let first = ProxyEndpoint(name: "First", host: "198.51.100.10", port: 9090)
        let second = ProxyEndpoint(name: "Second", host: "198.51.100.11", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [first, second]
        let hosts = Set((0..<100).map { "host\($0).nests.example" })
        func entries(_ promoted: [UUID: Set<String>]) throws -> [(filter: String, blocks: Bool)] {
            let json = try #require(
                ProxyNetworkConfig.subresourceBlockListJSON(
                    engine: ProxyRuleEngine(configuration: cfg), spaceID: nil, promotedHosts: promoted))
            let list = try #require(
                JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: [String: String]]])
            return try list.map {
                (try #require($0["trigger"]?["url-filter"]), $0["action"]?["type"] == "block")
            }
        }
        cfg.globalRules = try (0..<100).map {
            try #require(ProxyRule(rawPattern: "*-a\($0).example", action: .proxy(first.id)))
        }
        let many = try entries([first.id: hosts])
        #expect(
            many.count == 200 && many.prefix(100).allSatisfy(\.blocks) && !many.suffix(100).contains(where: \.blocks))
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "*.nests.example", action: .block)),
            try #require(ProxyRule(rawPattern: "*-one.example", action: .proxy(first.id))),
            try #require(ProxyRule(rawPattern: "*-two.example", action: .proxy(second.id))),
            try #require(ProxyRule(rawPattern: "*-three.example", action: .proxy(first.id))),
        ]
        let mixed = try entries([
            first.id: ["known-one.example", "known-three.example", "a.nests.example"], second.id: ["known-two.example"],
        ])
        // The last entry that matches decides, as in WebKit.
        for (host, blocked) in [
            ("known-one.example", false), ("other-one.example", true), ("known-two.example", false),
            ("other-two.example", true), ("known-three.example", false), ("other-three.example", true),
            ("a.nests.example", true),
        ] {
            let last = try mixed.last { try "https://\(host)/".contains(Regex($0.filter)) }
            #expect(last?.blocks == blocked, "\(host)")
        }
    }

    @Test
    func `Self-blocking CIDR containing loopback or a configured proxy server is rejected`() async {
        let server = ProxyEndpoint(name: "Corp", host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        let controller = await MainActor.run { ProxyController(initial: cfg) }

        let result = await controller.addRules(
            from: "127.0.0.0/8, ::1/128, 198.51.100.0/24, 192.0.2.0/24",
            action: .proxy(server.id),
            scope: .global
        )
        #expect(result.added == 1)
        #expect(result.rejected.count == 3)
        let stored = await MainActor.run { controller.configuration.globalRules.map(\.pattern) }
        #expect(stored == ["192.0.2.0/24"])
    }

    @Test
    func `All-traffic PAC respects bypassLocalhost false and ChromiumProxyConfig sets blockMode`() throws {
        let space = UUID()
        let server = ProxyEndpoint(name: "Corp", scheme: .http, host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.spaces[space] = SpaceProxyConfig(
            mode: .allTraffic, defaultEndpointID: server.id, rules: [], bypassLocalhost: false
        )

        let engine = ProxyRuleEngine(configuration: cfg)
        let pac = ProxyPACGenerator.script(engine: engine, spaceID: space)

        let context = try #require(JSContext())
        context.evaluateScript(
            """
            function dnsDomainIs(h, d) { return h.length >= d.length && h.substring(h.length - d.length) == d; }
            function shExpMatch(s, p) {
                var r = "^" + p.replace(/[.+^${}()|[\\]\\\\]/g, "\\\\$&").replace(/\\*/g, ".*").replace(/\\?/g, ".") + "$";
                return new RegExp(r).test(s);
            }
            """)
        context.evaluateScript(pac)

        func eval(_ url: String, _ host: String) -> String {
            context.objectForKeyedSubscript("FindProxyForURL")?.call(withArguments: [url, host])?.toString() ?? ""
        }

        // With bypassLocalhost = false in allTraffic mode, even localhost routes to the space proxy.
        #expect(eval("http://localhost:8080/", "localhost") == "PROXY 198.51.100.10:9090")
        #expect(eval("http://127.0.0.1:8080/", "127.0.0.1") == "PROXY 198.51.100.10:9090")
        // A page request does not get the proxy transport's implicit access.
        #expect(eval("https://198.51.100.10:9090/", "198.51.100.10") == "PROXY 198.51.100.10:9090")

        // Verify ChromiumProxyConfig blockMode transitions.
        let normal = ChromiumProxyConfig.build(engine: engine, spaceID: space)
        #expect(normal.blockMode == 0)
        #expect(normal.pacMandatory == true)

        var panicCfg = cfg
        panicCfg.manualKillSwitch = true
        let panic = ChromiumProxyConfig.build(engine: ProxyRuleEngine(configuration: panicCfg), spaceID: space)
        #expect(panic.blockMode == 1)
        #expect(panic.mode == "pac_script")
        #expect(panic.pacMandatory == true)

        let locked = ChromiumProxyConfig.build(
            engine: ProxyRuleEngine(configuration: cfg, lockedOut: true), spaceID: space
        )
        #expect(locked.blockMode == 2)
        #expect(locked.mode == "pac_script")
        #expect(locked.pacMandatory == true)

        let direct = ChromiumProxyConfig.build(engine: ProxyRuleEngine(configuration: .empty), spaceID: nil)
        #expect(direct.mode == "system")
        #expect(direct.pacMandatory == false)
        #expect(direct.blockMode == 0)
    }

    @Test
    func `ChromiumPage maps every Chromium proxy and PAC error code to proxyBlocked`() {
        let proxyCodes: [Int64] = [
            -111, -115, -120, -121, -127, -130, -131, -136, -170, -186, -187, -188, -323, -327, -364, -366, -367,
        ]
        for code in proxyCodes {
            #expect(ChromiumPage.isProxyError(code) == true)
            #expect(ChromiumPage.reason(code) == .proxyBlocked)
        }
        // Non-proxy codes retain their native classification.
        #expect(ChromiumPage.isProxyError(-3) == false)
        #expect(ChromiumPage.reason(-3) == nil)
        #expect(ChromiumPage.reason(-106) == .offline)
        #expect(ChromiumPage.reason(-202) == .certificate)
        #expect(ChromiumPage.reason(-102) == .unreachable)
    }
}
