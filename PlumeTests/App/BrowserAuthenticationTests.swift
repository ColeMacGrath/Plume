import AuthenticationServices
import Foundation
import Testing

@testable import Plume

#if os(macOS)
    import AppKit
#endif

/// Checks how a system sign-in ends, with requests made here and none from another app.
@Suite(.serialized)
@MainActor struct BrowserAuthenticationTests {
    /// Encodes the parts that a request from the system carries.
    ///
    /// The public type has no initializer of its own.
    @objc(PlumeSampleSignInRequest) private final class Sample: NSObject, NSSecureCoding {
        static let supportsSecureCoding = true
        let url: URL

        init(_ url: URL) { self.url = url }
        init?(coder: NSCoder) { nil }

        func encode(with coder: NSCoder) {
            coder.encode(UUID() as NSUUID, forKey: "uuid")
            coder.encode(url as NSURL, forKey: "url")
            coder.encode(ASWebAuthenticationSession.Callback.customScheme("sample-app"), forKey: "callback")
        }
    }

    /// Counts what the app that asked for the sign-in would hear.
    private final class Requester: NSObject, ASWebAuthenticationSessionRequestDelegate {
        private(set) var endings = 0

        func authenticationSessionRequest(
            _ request: ASWebAuthenticationSessionRequest, didCancelWithError error: any Error
        ) {
            endings += 1
        }
    }

    private func request(_ requester: Requester) throws -> ASWebAuthenticationSessionRequest {
        let url = try #require(URL(string: "https://sign-in.invalid/authorize"))
        let archive = NSKeyedArchiver(requiringSecureCoding: true)
        archive.setClassName(NSStringFromClass(ASWebAuthenticationSessionRequest.self), for: Sample.self)
        archive.encode(Sample(url), forKey: NSKeyedArchiveRootObjectKey)
        archive.finishEncoding()
        let request = try #require(
            try NSKeyedUnarchiver.unarchivedObject(
                ofClass: ASWebAuthenticationSessionRequest.self, from: archive.encodedData))
        request.delegate = requester
        return request
    }

    private var windows: Set<ObjectIdentifier> { Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init)) }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() && .now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// The system holds back every later sign-in until the browser confirms the end of a withdrawn one.
    @Test func `A withdrawn sign-in is confirmed once and the next one can start`() async throws {
        // The real window shows a fixed page. An unprepared address would go to the network.
        var pages: [WebKitPage] = []
        let websites = FakeWebsiteStorage {
            let page = WebKitPage(
                restoration: PageRestoration(address: AddressInput.destination("https://sign-in.invalid/authorize")),
                simulated: "<title>Offline sign-in</title><p>Nothing here leaves this Mac.</p>")
            pages.append(page)
            return page
        }
        let sessions = WindowSessions(testing: ScriptPolicy(), websites: websites)
        let browser = BrowserAuthentication()
        browser.register(sessions, manager: nil)
        defer { browser.cancelCurrent() }
        let before = windows
        let first = Requester()
        let withdrawn = try request(first)
        browser.begin(withdrawn)
        try await wait { windows.count == before.count + 1 }
        #expect(first.endings == 0)
        try await wait { pages.first?.status.decoration.title == "Offline sign-in" }

        // Another request can’t interrupt it, and withdrawing a different one changes nothing.
        let second = Requester()
        let early = try request(second)
        browser.begin(early)
        try await wait { second.endings == 1 }
        browser.cancel(early)
        try await Task.sleep(for: .milliseconds(100))
        #expect(first.endings == 0 && windows.count == before.count + 1)

        browser.cancel(withdrawn)
        try await wait { first.endings == 1 && windows == before }

        let third = Requester()
        browser.begin(try request(third))
        try await wait { windows.count == before.count + 1 }
        #expect(third.endings == 0)
        // This one ends while its page is still opening.
        browser.cancelCurrent()
        try await wait { third.endings == 1 && windows == before }
        #expect(first.endings == 1 && second.endings == 1)
        // The refused request never got a page, and no page met an address without its prepared answer.
        #expect(websites.requests == 2 && pages.count == 2)
        #expect(pages.allSatisfy { $0.status.failure == nil })
    }
}
