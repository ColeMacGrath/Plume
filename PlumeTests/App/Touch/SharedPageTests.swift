import Foundation
import Testing
import WebKit  // plume-allow: tests the web view that the share sheet receives

@testable import Plume

/// Tests which page the share sheet may put on the Home Screen.
@MainActor struct SharedPageTests {
    private func page(private isPrivate: Bool = false) throws -> (DocumentSurface, URL) {
        let configuration = WKWebViewConfiguration()  // plume-allow: an empty offline page
        if isPrivate { configuration.websiteDataStore = .nonPersistent() }
        let page = DocumentSurface(frame: .zero, configuration: configuration)
        let url = try #require(URL(string: "https://birds.example/nest"))
        page.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<title>Nest</title>")
        return (page, url)
    }

    private func finish(_ page: DocumentSurface) async throws {
        for _ in 0..<200 where page.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!page.isLoading)
    }

    @Test func `Only the page at the shared address is offered`() async throws {
        let (page, url) = try page()
        try await finish(page)
        #expect(page.shared(as: url) as? DocumentSurface === page)
        #expect(page.shared(as: try #require(URL(string: "https://birds.example/other"))) == nil)
        #expect(page.shared(as: try #require(URL(string: "http://birds.example/nest"))) == nil)
    }

    @Test func `A private page is never offered`() async throws {
        let (page, url) = try page(private: true)
        try await finish(page)
        #expect(page.shared(as: url) == nil)
    }
}
