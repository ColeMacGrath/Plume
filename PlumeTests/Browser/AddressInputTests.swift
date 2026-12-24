import Foundation
import Testing

@testable import Plume

/// Covers address parsing independently of WebKit or network access.
struct AddressInputTests {
    @Test(arguments: [
        ("例子。测试/path", "https://xn--fsqu00a.xn--0zwm56d/path"),
        ("example．com/reset?item=sample", "https://example.com/reset?item=sample"),
        ("example｡com#sample", "https://example.com#sample"),
        ("example.com", "https://example.com"),
        (" http://EXAMPLE.com/path ", "https://EXAMPLE.com/path"),
        ("example.com:8443/a b", "https://example.com:8443/a%20b"),
        ("localhost?item=example", "https://localhost?item=example"),
        ("LOCALHOST#example", "https://LOCALHOST#example"),
        ("localhost:8080", "https://localhost:8080"),
        ("[::1]:8888", "https://[::1]:8888"),
        ("127.0.0.1", "https://127.0.0.1"),
        ("bücher.example", "https://xn--bcher-kva.example"),
        ("例子.测试", "https://xn--fsqu00a.xn--0zwm56d"),
    ])
    func `Web input upgrades to HTTPS and uses encoded domains`(input: String, expected: String) {
        #expect(AddressInput.destination(input)?.url.absoluteString == expected)
    }

    @Test(arguments: [
        "feathers", "flight feathers", "C++ & Swift", "a=b#c", "café ☕️", "find example.com", "tcp/ip",
        "1/2 cup and/or 3/4",
    ])
    func `A search keeps the words in one parameter`(input: String) throws {
        let result = try #require(AddressInput.destination(input))
        #expect(result.authority == "www.google.com")
        #expect(result.url.path() == "/search")
        let parts = try #require(URLComponents(url: result.url, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems == [URLQueryItem(name: "q", value: input)])
        #expect(parts.percentEncodedQuery?.contains("+") == false)
    }

    @Test(arguments: [
        "", "  ", "https://", "https:///example.com", "about:blank", "file:///example", "file///test", "https//birds",
        "//example.com",
        "javascript:void(0)", "data:text/plain,example", "mailto:a@example.com", "app://example.com",
        "https://user:password@example.com", "user@example.com", "example.com:65536", "example.com:0",
        "https://example.com:", "https://example.com:00080", "https://%61.example", "127.1", "0177.0.0.1",
        "010.0.0.1", "192.168.8.01", "192.168.8.1.", "0xc0.168.8.1",
        "https://example.com\\other", "exa\nmple.com", "https://safe.example/\u{202E}evil",
        "exam\u{2066}ple.com", "https://example..com", "bad host://example.com",
        "~/Documents/plan.pdf", "~robin", "./notes/plan", "../plan", "Users/robin/plan", "server/share/plan",
        "robin@birds.example hunter2", "login robin@birds.example", "plan\u{202E}gpj", "bird\u{200F}s nest",
    ])
    func `Unusable or misleading input never becomes a search`(input: String) {
        #expect(AddressInput.destination(input) == nil)
    }

    @Test(arguments: [("nas/", "https://nas/"), ("router:8443/", "https://router:8443/")])
    func `A single name with a slash opens a local device`(input: String, expected: String) {
        #expect(AddressInput.destination(input)?.url.absoluteString == expected)
    }

    @Test(arguments: ["10.0.0.1", "172.16.0.1", "172.31.255.254", "192.168.8.1:8080"])
    func `Direct private IPv4 input tries HTTPS with an isolated HTTP choice`(host: String) throws {
        let address = try #require(AddressInput.destination(host))
        #expect(address.url.scheme == "https")
        let upgrade = try #require(address.upgrade)
        #expect(upgrade.plain.scheme == "http")
        let mismatch = URLError(.secureConnectionFailed, userInfo: [NSURLErrorFailingURLErrorKey: address.url])
        #expect(upgrade.permits(mismatch))
        #expect(AddressInput.destination("https://" + host)?.upgrade == nil)
        #expect(WebAddress.submitted(upgrade.plain)?.upgrade == nil)
    }

    @Test(arguments: [
        "172.15.0.1", "172.32.0.1", "192.169.0.1", "169.254.0.1", "192.168.1.1.example", "10.1.2.3.example",
        "192.168.example.8.1.invalid",
    ])
    func `Other literal or named hosts retain the ordinary HTTPS policy`(host: String) {
        #expect(AddressInput.destination(host)?.upgrade == nil)
    }

    @Test func `Both raw and encoded lengths are bounded`() {
        #expect(AddressInput.destination(String(repeating: "x", count: 8193)) == nil)
        #expect(AddressInput.destination(String(repeating: "ü", count: 2000)) == nil)
        #expect(AddressInput.destination(String(repeating: "a", count: 64) + ".example") == nil)
    }

    @Test func `An international lookalike is displayed as ASCII with its actual suffix`() throws {
        let result = try #require(AddressInput.destination("https://\u{0430}pple.example:8443/"))
        #expect(result.authority.hasPrefix("xn--"))
        #expect(result.authority.hasSuffix(".example:8443"))
        let ascii = result.authority.allSatisfy(\.isASCII)
        #expect(ascii)
    }
}
