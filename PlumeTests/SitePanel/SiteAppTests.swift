import Foundation
import Testing

@testable import Plume

/// Tests which page can be handed to the app of its website, and when Plume refuses.
@MainActor struct SiteAppTests {
    private let page = PageNavigation()

    init() { page.scripts = ScriptPolicy() }

    private func show(_ site: String, secure: Bool = true) throws -> WebAddress {
        let url = try #require(URL(string: site))
        let address = try #require(WebAddress(url))
        page.location = .web(address, secure: secure)
        page.showingScripts = true
        return address
    }

    private func model(_ links: FakeUniversalLinks) async -> SiteAppModel {
        let model = SiteAppModel(links: links)
        await model.look(for: SiteAppModel.address(of: page))
        return model
    }

    @Test func `The exact page opens in the app and closes the panel`() async throws {
        let address = try show("https://birds.example/nest?id=7#eggs")
        let links = FakeUniversalLinks()
        let model = await model(links)
        #expect(model.app?.name == "Birdhouse" && links.opened.isEmpty)
        await model.open(page)
        #expect(links.opened == [address])
        #expect(!model.failed && !model.opening && !page.showingScripts)
    }

    @Test(arguments: [("https://birds.example", false), ("http://birds.example", true)])
    func `A page without a trusted connection offers no app`(site: String, secure: Bool) async throws {
        _ = try show(site, secure: secure)
        #expect(SiteAppModel.address(of: page) == nil)
        #expect(await model(FakeUniversalLinks()).app == nil)
    }

    @Test func `A loading page offers no app`() async throws {
        _ = try show("https://birds.example")
        page.progress = 0.5
        #expect(SiteAppModel.address(of: page) == nil)
    }

    @Test func `A site without an app shows nothing`() async throws {
        _ = try show("https://birds.example")
        #expect(await model(FakeUniversalLinks(nil)).app == nil)
    }

    @Test func `A page that moved on is never handed over`() async throws {
        _ = try show("https://birds.example/one")
        let links = FakeUniversalLinks()
        let model = await model(links)
        _ = try show("https://birds.example/two")
        await model.open(page)
        #expect(links.opened.isEmpty)
    }

    @Test func `An app replaced after the button appeared needs a second choice`() async throws {
        let address = try show("https://birds.example")
        let links = FakeUniversalLinks()
        let model = await model(links)
        links.found = FakeUniversalLinks.example(build: 2)
        await model.open(page)
        #expect(links.opened.isEmpty && model.failed && model.app == links.found)
        await model.open(page)
        #expect(links.opened == [address] && !model.failed)
    }

    @Test func `An app that refuses keeps the panel open and says so`() async throws {
        _ = try show("https://birds.example")
        let model = await model(FakeUniversalLinks(accepts: false))
        await model.open(page)
        #expect(model.failed && page.showingScripts)
    }

    @Test func `Without Apple’s permission macOS is never asked`() async throws {
        let address = try show("https://birds.example")
        try #require(!SystemUniversalLinks.permitted)
        #expect(await SystemUniversalLinks().app(for: address) == nil)
        #expect(await !SystemUniversalLinks().open(address, in: FakeUniversalLinks.example()))
    }
}
