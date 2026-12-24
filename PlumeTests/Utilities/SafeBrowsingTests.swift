import Foundation
import Network
import Synchronization
import Testing

@testable import Plume

/// Offline Google v5 response, routing and credential checks.
///
/// No request is sent.
@MainActor struct SafeBrowsingTests {
    @Test func sessionKey() async throws {
        #if DEBUG
            try #require(!BrowsingKey.persistent)
            let key = BrowsingKey()
            let input = String(repeating: "a", count: 39)
            #expect(await key.read() == nil)
            #expect(await key.replace(input))
            #expect(!(await key.replace(input + "\r\n")))
            #expect(!(await key.replace("https://example.invalid/" + input)))
            #expect(await key.read() == input)
            #expect(await key.replace(nil))
            #expect(await key.read() == nil)
        #endif
    }

    @Test func withheldAddresses() throws {
        for address in [
            "https://localhost/", "http://example.com", "https://host.local/", "https://[::1]/",
            "https://192.168.0.2/", "https://172.16.1.1/", "https://127.0.0.1/", "https://10.0.0.1/",
            "https://test.invalid/", "https://user@example.com", "file:///test", "https://[fd00::1]/",
        ] {
            let url = try #require(URL(string: address))
            #expect(ThreatLookup.hashes(url).isEmpty)
        }
    }

    @Test func publicExpressions() throws {
        let url = try #require(
            URL(string: "https://a.b.c.d.e.f.com/a//b/%252e%252e/c/d/e/file?q=some%2520text#private"))
        let expressions = ThreatLookup.expressions(url)
        #expect(expressions.contains("a.b.c.d.e.f.com/a/c/d/e/file?q=some%20text"))
        #expect(expressions.contains("f.com/"))
        #expect(expressions.count == 30)
        let hashes = ThreatLookup.hashes(url)
        #expect(hashes.count == expressions.count)
        let prefixes = Set(hashes.map { Data($0.prefix(4)) })
        let destination = try #require(ThreatLookup.destination(prefixes))
        #expect(destination.host() == "safebrowsing.googleapis.com")
        #expect(!destination.absoluteString.contains("f.com"))
        #expect(!destination.absoluteString.contains("private"))
        let items = try #require(URLComponents(url: destination, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.allSatisfy { $0.name == "hashPrefixes" })
        #expect(Set(items.compactMap(\.value)) == Set(prefixes.map { $0.base64EncodedString() }))
        #expect(ThreatLookup.destination([]) == nil)
        #expect(ThreatLookup.destination(hashes) == nil)
        #expect(ThreatLookup.destination([Data(repeating: 251, count: 4)])?.absoluteString.contains("%2B") == true)
    }

    /// Google’s own examples, as published with the rules.
    @Test(arguments: [
        (
            "https://a.b.com/1/2.html?param=1",
            ["a.b.com", "b.com"], ["/1/2.html?param=1", "/1/2.html", "/", "/1/"]
        ),
        (
            "https://a.b.c.d.e.f.com/1.html",
            ["a.b.c.d.e.f.com", "c.d.e.f.com", "d.e.f.com", "e.f.com", "f.com"], ["/1.html", "/"]
        ),
        ("https://1.2.3.4/1/", ["1.2.3.4"], ["/1/", "/"]),
        ("https://example.co.uk/1", ["example.co.uk"], ["/1", "/"]),
    ])
    func googlesExamples(address: String, hosts: [String], paths: [String]) throws {
        let url = try #require(URL(string: address))
        #expect(ThreatLookup.expressions(url) == Set(hosts.flatMap { host in paths.map { host + $0 } }))
    }

    /// A suffix shared by unrelated sites is never looked up, and what lies between it and the page always is.
    @Test(arguments: [
        ("a.b.c.d.e.example.co.uk", ["c.d.e.example.co.uk", "d.e.example.co.uk", "e.example.co.uk", "example.co.uk"]),
        ("www.school.pvt.k12.ma.us", ["school.pvt.k12.ma.us"]),
        ("blog.someone.github.io", ["someone.github.io"]),
        ("www.xn--80ak6aa92e.xn--p1ai", ["xn--80ak6aa92e.xn--p1ai"]),
        ("co.uk", []),
    ])
    func sharedSuffixes(host: String, others: [String]) throws {
        let url = try #require(URL(string: "https://\(host)/"))
        #expect(ThreatLookup.expressions(url) == Set(([host] + others).map { $0 + "/" }))
    }

    /// Encoding an address again and again, or with bytes that aren’t text, doesn’t hide it.
    @Test func deepEncodingIsChecked() throws {
        func paths(_ path: String) throws -> Set<String> {
            ThreatLookup.expressions(try #require(URL(string: "https://example.com" + path)))
        }
        let plain = try paths("/bad/a")
        #expect(plain == ["example.com/", "example.com/bad/", "example.com/bad/a"])
        #expect(try paths("/%" + String(repeating: "25", count: 40) + "62ad/a") == plain)
        #expect(try paths("/%" + String(repeating: "25", count: 2500) + "62ad/a") == plain)
        // One escape can finish another: the inner one gives the last digit of the outer.
        #expect(try paths("/%6%32ad/a") == plain)
        #expect(try paths("/%FF/a") == ["example.com/", "example.com/%FF/", "example.com/%FF/a"])
        #expect(try paths("/x%5Cy") == ["example.com/", "example.com/x\\y"])
        #expect(try paths("/50%25/a") == ["example.com/", "example.com/50%25/", "example.com/50%25/a"])
        #expect(try paths("/bad/.//%2e/x/../a") == plain)
        #expect(try paths("/bad/x/..") == ["example.com/", "example.com/bad/"])
    }

    /// An IPv6 address that stands for an IPv4 one is looked up as that one.
    @Test(
        arguments: [
            ("[::ffff:8.8.8.8]", "8.8.8.8/"), ("[::ffff:808:808]", "8.8.8.8/"), ("[64:ff9b::808:808]", "8.8.8.8/"),
            ("[2001:DB8:0:0:1:0:0:1]", "[2001:db8::1:0:0:1]/"), ("[::ffff:192.168.0.2]", nil),
            ("[64:ff9b::a00:1]", nil),
            ("[::ffff:127.0.0.1]", nil), ("[fe80::1]", nil),
        ] as [(String, String?)])
    func addressForms(host: String, expected: String?) throws {
        let url = try #require(URL(string: "https://\(host)/"))
        #expect(ThreatLookup.expressions(url) == Set([expected].compactMap(\.self)))
    }

    /// Only Google’s attribute-free details may stop a page.
    @Test(arguments: [([], true), (["CANARY"], false), (["FRAME_ONLY"], false), (["SOMETHING_NEW"], false)])
    func attributes(_ attributes: [String], blocks: Bool) throws {
        let hash = Data(repeating: 3, count: 32)
        let reply: [String: Any] = [
            "cacheDuration": "300s",
            "fullHashes": [
                [
                    "fullHash": hash.base64EncodedString(),
                    "fullHashDetails": [["threatType": "SOCIAL_ENGINEERING", "attributes": attributes]],
                ]
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: reply)
        #expect(try ThreatLookup.parse(data, prefixes: [Data(hash.prefix(4))]).matches.contains(hash) == blocks)
    }

    /// A page that opens while many checks run waits for its own instead of opening unchecked.
    @Test func manyChecksWaitTheirTurn() async throws {
        #if DEBUG
            let running = Mutex(0)
            let most = Mutex(0)
            let gate = AsyncStream<Void>.makeStream()
            let service = SafeBrowsing { prefixes, _ in
                let now = running.withLock {
                    $0 += 1; return $0
                }
                most.withLock { $0 = max($0, now) }
                for await _ in gate.stream { break }
                running.withLock { $0 -= 1 }
                return .success(ThreatLookup.Answer(matches: [], expires: .now + .seconds(60)))
            }
            await service.change(String(repeating: "a", count: 39))
            try #require(service.connected)
            let bridge = WebKitProxyBridge(controller: ProxyController(), spaceID: nil)
            let checks = try (0..<40).map { number in
                let url = try #require(URL(string: "https://example\(number).com/"))
                return Task { await service.threat(url, bridge: bridge, cache: SafeBrowsing.Cache()) }
            }
            while running.withLock({ $0 }) < SafeBrowsing.limit { try await Task.sleep(for: .milliseconds(5)) }
            gate.continuation.finish()
            for check in checks { #expect(await check.value == false) }
            #expect(most.withLock { $0 } == SafeBrowsing.limit)
            // Turning the service off ends the wait.
            await service.change(nil)
            #expect(!service.connected)
        #endif
    }

    @Test func credentialAndResponseBoundary() throws {
        let fake = String(repeating: "k", count: 39)
        let request = try #require(ThreatLookup.request([Data(repeating: 1, count: 4)], key: fake))
        let url = try #require(request.url)
        #expect(url.scheme == "https")
        #expect(url.host() == "safebrowsing.googleapis.com")
        #expect(!url.absoluteString.contains(fake))
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == fake)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "Referer") == nil)
        func accepts(_ target: URL, _ status: Int, _ mime: String, _ size: Int) throws -> Bool {
            let response = try #require(
                HTTPURLResponse(
                    url: target, statusCode: status, httpVersion: nil,
                    headerFields: ["Content-Type": mime, "Content-Length": String(size)]))
            return ThreatLookup.accepts(response, for: url)
        }
        #expect(try accepts(url, 200, "application/json", 65536))
        #expect(try !accepts(url, 200, "application/json", 65537))
        #expect(try !accepts(url, 200, "text/html", 32))
        #expect(try !accepts(url.appending(path: "other"), 200, "application/json", 32))
        for status in [302, 403, 429, 500] {
            #expect(try !accepts(url, status, "application/json", 32))
        }
    }

    @Test func checkedDocumentAndErrors() throws {
        let base = try #require(URL(string: "https://example.com/room?x=1"))
        let fragment = try #require(URL(string: "https://example.com/room?x=1#audio"))
        let other = try #require(URL(string: "https://example.com/room?x=2"))
        #expect(ChromiumPage.sameDestination(base, fragment))
        #expect(!ChromiumPage.sameDestination(base, other))
        #expect(!ChromiumPage.sameDestination(nil, fragment))
        #expect(ThreatLookup.failure(403) == .rejected)
        #expect(ThreatLookup.failure(429) == .quota)
        #expect(ThreatLookup.failure(502) == .service)
        #expect(ThreatLookup.failure(200) == .invalidResponse)
    }

    @Test func fullHashRequired() throws {
        let hash = Data(repeating: 1, count: 32)
        let collision = hash.prefix(31) + Data([2])
        let prefixes = Set([Data(hash.prefix(4))])
        let reply: [String: Any] = [
            "cacheDuration": "300s",
            "fullHashes": [["fullHash": hash.base64EncodedString(), "fullHashDetails": [["threatType": "MALWARE"]]]],
        ]
        let data = try JSONSerialization.data(withJSONObject: reply)
        let result = try ThreatLookup.parse(data, prefixes: prefixes)
        #expect(result.matches.contains(hash))
        #expect(!result.matches.contains(collision))
        #expect(result.expires > .now)
        #expect(throws: (any Error).self) { try ThreatLookup.parse(data, prefixes: [Data(repeating: 2, count: 4)]) }
        for invalid in ["{}", "[]", #"{"cacheDuration":"-1s"}"#, #"{"cacheDuration":"NaNs"}"#] {
            #expect(throws: (any Error).self) { try ThreatLookup.parse(Data(invalid.utf8), prefixes: prefixes) }
        }
        let empty = try ThreatLookup.parse(Data(#"{"cacheDuration":"10s"}"#.utf8), prefixes: prefixes)
        #expect(empty.matches.isEmpty)
    }

    @Test func requiredRouteNeverFallsBack() throws {
        let page = try #require(URL(string: "https://example.com/"))
        let service = try #require(ThreatLookup.destination([Data(repeating: 0, count: 4)]))
        var config = ProxyConfigurationSet()
        func route() -> [ProxyConfiguration]? {
            SafeBrowsing.route(page: page, service: service, controller: ProxyController(initial: config), space: nil)
        }
        #expect(route()?.isEmpty == true)
        let first = ProxyEndpoint(name: "First", scheme: .http, host: "127.0.0.1", port: 9)
        let second = ProxyEndpoint(name: "Second", scheme: .http, host: "127.0.0.1", port: 10)
        config.endpoints = [first, second]
        config.globalRules = [try #require(ProxyRule(rawPattern: "example.com", action: .proxy(first.id)))]
        let proxies = try #require(route())
        #expect(proxies.count == 1)
        #expect(proxies.first?.allowFailover == false)
        config.services = ProxyServices(paused: [.safeBrowsing: true])
        #expect(route() == nil)
        let space = UUID()
        config.spaces[space] = SpaceProxyConfig(paused: [.safeBrowsing: false])
        let scoped = SafeBrowsing.route(
            page: page, service: service, controller: ProxyController(initial: config), space: space)
        #expect(scoped?.first?.allowFailover == false)
        #expect(route() == nil)
        config.services = nil
        config.globalRules.append(try #require(ProxyRule(rawPattern: "googleapis.com", action: .proxy(second.id))))
        #expect(route() == nil)
        config.globalRules = []
        config.manualKillSwitch = true
        #expect(route() == nil)
    }
}
