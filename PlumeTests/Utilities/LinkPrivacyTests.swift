import Foundation
import Testing
import WebKit

@testable import Plume

/// Exercises privacy defaults and preservation of the original destination.
@MainActor struct LinkPrivacyTests {
    @Test(arguments: [
        ("?utm_source=a", ""),
        ("?keep=a+b&utm_campaign=x&keep=%2F#part", "?keep=a+b&keep=%2F#part"),
        ("?gclid=a&FbClId=b&x=%26%3D", "?x=%26%3D"),
        ("?utm_source=a&sig=1", "?utm_source=a&sig=1"),
        ("?utm_source=a&X-Amz-Signature=s", "?utm_source=a&X-Amz-Signature=s"),
        ("?utm_source=x&next=other", "?utm_source=x&next=other"),
        ("?utm_source=a&%73ig=1", "?utm_source=a&%73ig=1"),
        ("?foo=utm_source#?gclid=1", "?foo=utm_source#?gclid=1"),
        ("?utm_source=x&&key=value", "?utm_source=x&&key=value"),
    ])
    func `Only explicit tracking fields disappear and other bytes stay identical`(input: String, expected: String)
        throws
    {
        let base = "https://birds.example:8443/a%2Fb"
        let url = try #require(URL(string: base + input))
        let original = try #require(WebAddress(url))
        let result = LinkPrivacy.clean(original)
        #expect(result.url.absoluteString == base + expected)
        #expect(result.authority == original.authority)
        #expect(LinkPrivacy.clean(result) == result)
    }

    @Test func `An upgrade never grants permission to send a plaintext request`() throws {
        let insecure = try #require(URL(string: "http" + "://birds.example:80/path?q=1"))
        let encrypted = try #require(LinkPrivacy.upgrade(insecure))
        #expect(encrypted.url.absoluteString == "https://birds.example/path?q=1")
        #expect(!NavigationPolicy.allows(insecure, mainFrame: true, allowsLocal: false))
        #expect(LinkPrivacy.upgrade(URL(string: "http" + "://birds.example:8080/path")) == nil)
        var spoof = try #require(URLComponents(string: "http://birds.example"))
        spoof.user = "fake"
        let credentialURL = try #require(spoof.url)
        #expect(LinkPrivacy.upgrade(credentialURL) == nil)
    }

    @Test func `A cleartext offer is tied to the exact failed upgrade and an unmodified GET`() throws {
        let input = try #require(AddressInput.destination("http://birds.example:80/nest"))
        let offer = try #require(input.upgrade)
        #expect(offer.site == "birds.example:80")
        #expect(input.url.absoluteString == "https://birds.example/nest")
        let failure = URLError(.cannotConnectToHost, userInfo: [NSURLErrorFailingURLErrorKey: input.url])
        #expect(offer.permits(failure))
        #expect(!offer.permits(URLError(.timedOut)))
        #expect(WebAddress(input.url)?.upgrade == nil)
        let other = try #require(URL(string: "https://birds.example/other"))
        #expect(!offer.permits(URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: other])))
        #expect(offer.matches(URLRequest(url: offer.plain)))
        for name in ["Authorization", "Cookie", "Referer", "Proxy-Authorization"] {
            var request = URLRequest(url: offer.plain)
            request.setValue("sample", forHTTPHeaderField: name)
            #expect(!offer.matches(request))
        }
        var request = URLRequest(url: offer.plain)
        request.httpBody = Data([1])
        #expect(!offer.matches(request))
        request.httpBody = nil
        request.httpMethod = "POST"
        #expect(!offer.matches(request))
        #expect(AddressInput.destination("http://birds.example/nest?code=sample")?.upgrade == nil)
        #expect(AddressInput.destination("http://birds.example/nest#private")?.upgrade == nil)
    }

    @Test(arguments: [
        ("localhost:8080", true), ("127.0.0.1:5173", true), ("[::1]:9090", true),
        ("localhost", false), ("localhost:443", false), ("localhost.example:8080", false),
        ("127.0.0.2:8080", false), ("birds.example:8080", false),
    ])
    func `Only explicitly typed local ports qualify for a protocol mismatch`(authority: String, allowed: Bool) throws {
        let address = try #require(AddressInput.destination("http://" + authority))
        let offer = try #require(address.upgrade)
        let failure = URLError(.secureConnectionFailed, userInfo: [NSURLErrorFailingURLErrorKey: address.url])
        #expect(offer.permits(failure) == allowed)
        let linked = try #require(WebAddress.submitted(offer.plain)?.upgrade)
        #expect(!linked.permits(failure))
        for code in [
            URLError.Code.serverCertificateUntrusted, .serverCertificateHasBadDate,
            .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRequired,
            .clientCertificateRejected, .appTransportSecurityRequiresSecureConnection,
        ] {
            let trust = URLError(code, userInfo: [NSURLErrorFailingURLErrorKey: address.url])
            #expect(!offer.permits(trust))
            let nested = URLError(
                .secureConnectionFailed,
                userInfo: [
                    NSURLErrorFailingURLErrorKey: address.url, NSUnderlyingErrorKey: trust as NSError,
                ])
            #expect(!offer.permits(nested))
        }
    }

    @Test(arguments: ["http://localhost:8080/nest", "http://birds.example/nest"])
    func `A certificate failure in any branch prevents the HTTP warning`(target: String) throws {
        let address = try #require(AddressInput.destination(target))
        let offer = try #require(address.upgrade)
        let reason: URLError.Code = target.contains("localhost") ? .secureConnectionFailed : .timedOut
        let refused = URLError(.cannotConnectToHost) as NSError
        func failure(_ causes: [NSError]) -> URLError {
            URLError(
                reason,
                userInfo: [
                    NSURLErrorFailingURLErrorKey: address.url,
                    NSUnderlyingErrorKey: refused,
                    NSMultipleUnderlyingErrorsKey: causes,
                ])
        }
        let nested = URLError(
            .cannotConnectToHost,
            userInfo: [
                NSUnderlyingErrorKey: URLError(.serverCertificateUntrusted) as NSError
            ])
        #expect(!offer.permits(failure([refused, nested as NSError])))
        #expect(offer.permits(failure([refused])))
        #expect(!offer.permits(failure(Array(repeating: refused, count: 9))))
    }

    @Test func `Exceptions are local, exact, revocable and fail closed`() async {
        let list = HTTPExceptions()
        let other = HTTPExceptions()
        let name = "birds.example:80"
        #expect(await list.change(name, allow: true))
        await other.prepare()
        #expect(list.allows(name))
        #expect(!list.allows("birds.example:8080"))
        #expect(!list.allows("young.birds.example:80"))
        #expect(!other.allows(name))
        #expect(!(await list.change("*.example:80", allow: true)))
        #expect(await list.change(name, allow: false))
        #expect(!list.allows(name))
        let unavailable = HTTPExceptions(save: { _ in throw LocalStorage.Failure.invalid })
        #expect(!(await unavailable.change(name, allow: true)))
        #expect(!unavailable.allows(name))
    }

    @Test func `An open private tab never gets a saved list`() async throws {
        let window = PrivateSession(offlineDocument: "<p>Private</p>")
        defer { window.tabs.shutdown() }
        await window.tabs.restore(UUID())
        let address = try #require(AddressInput.destination("http://birds.example"))
        try #require(window.tabs.visitFromStart(address))
        let page = try #require(window.tabs.current)
        #expect(page.navigation.httpExceptions == nil)
    }

    @Test func `Link exceptions never follow a person to a different space`() {
        let a = WebKitStorage()
        let b = WebKitStorage()
        a.links.toggle("birds.example")
        #expect(!a.links.cleans("birds.example"))
        #expect(a.links.cleans("birds.example:444"))
        #expect(b.links.cleans("birds.example"))
        a.links.clear()
        #expect(a.links.cleans("birds.example"))
    }

    @Test func `Private browsing keeps upgrade protection and asks sites not to sell data`() throws {
        let page = WebKitPage(storage: WebKitStorage())
        defer { page.close() }
        let view = try #require(page.open { _ in } as? WKWebView)
        let prefs = try #require(view.configuration.defaultWebpagePreferences)
        #expect(prefs.preferredHTTPSNavigationPolicy == .errorOnFailure)
        if #available(macOS 27, *) { #expect(prefs.globalPrivacyControlEnabled) }
        #expect(view.configuration.webExtensionController == nil)
    }
}
