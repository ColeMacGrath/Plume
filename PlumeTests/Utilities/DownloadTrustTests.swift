import Foundation
import Testing

@testable import Plume

/// Checks which sites may save files without a question, and that nothing else gets that right.
@MainActor struct DownloadTrustTests {
    /// Keeps the sites of a simulated space.
    private final class Shelf {
        var sites: Set<String> = []
        var fails = false
        var reads = 0

        func read() throws -> Set<String> {
            reads += 1
            if fails { throw LocalStorage.Failure.invalid }
            return sites
        }

        func write(_ next: Set<String>) throws {
            if fails { throw LocalStorage.Failure.invalid }
            sites = next
        }
    }

    private let shelf = Shelf()

    private func trust() -> DownloadTrust {
        DownloadTrust(read: { [shelf] in try shelf.read() }, write: { [shelf] in try shelf.write($0) })
    }

    private func page(_ trust: DownloadTrust, downloads: DownloadsModel) -> PageNavigation {
        let page = FakePage.website().navigation
        page.downloads = downloads
        page.canAnswer = { true }
        page.scripts = ScriptPolicy(downloads: trust)
        return page
    }

    /// Asks for a file and answers the question, if one appears.
    ///
    /// - Returns: Whether the file may be saved, and the question that appeared.
    private func save(
        _ name: String, on page: PageNavigation, answer: String? = nil
    ) async -> (saved: Bool, question: PageQuestion.Kind?) {
        var saved: Bool?
        let pending = Task { saved = await page.confirmGeneratedDownload(name: name, mime: nil) }
        let limit = ContinuousClock.now + .seconds(2)
        while saved == nil, page.panels.question == nil, .now < limit { await Task.yield() }
        let question = page.panels.question
        if let question { page.panels.finish(question, value: answer) }
        await pending.value
        return (saved ?? false, question?.kind)
    }

    @Test func `A trusted site saves later files without a question, also after a restart`() async throws {
        let downloads = DownloadsModel(), first = trust()
        let page = page(first, downloads: downloads), site = try #require(page.secureSite)
        let asked = await save("notes.csv", on: page, answer: PageQuestion.always)
        #expect(asked.saved && asked.question == .generatedDownload(remembers: true))
        await first.flush()
        #expect(shelf.sites == [site])
        let next = await save("more.csv", on: page)
        #expect(next.saved && next.question == nil)
        let later = await save("later.csv", on: self.page(trust(), downloads: downloads))
        #expect(later.saved && later.question == nil)
    }

    @Test(arguments: [nil, "", "Always", "always "])
    func `Only the exact answer is remembered`(answer: String?) async {
        let downloads = DownloadsModel(), trust = trust()
        let result = await save("notes.csv", on: page(trust, downloads: downloads), answer: answer)
        await trust.flush()
        #expect(result.saved == (answer != nil))
        #expect(shelf.sites.isEmpty && trust.sites.isEmpty)
    }

    @Test(arguments: ["Tool.dmg", "setup.pkg", "receipt.pdf.app", "run.command", "notes"])
    func `A trusted site still asks before a file that can run`(name: String) async throws {
        let downloads = DownloadsModel(), page = page(trust(), downloads: downloads)
        shelf.sites = [try #require(page.secureSite)]
        let result = await save(name, on: page)
        #expect(!result.saved && result.question == .generatedDownload(remembers: false))
    }

    /// The page can’t choose to be remembered through a file that never offers it.
    @Test func `An answer about an app never trusts the site`() async {
        let downloads = DownloadsModel(), trust = trust()
        let result = await save("Tool.dmg", on: page(trust, downloads: downloads), answer: PageQuestion.always)
        await trust.flush()
        #expect(result.saved && shelf.sites.isEmpty)
    }

    /// A site that turned bad could load itself again and again, so a new document doesn’t start a new count.
    @Test func `A trusted site asks again after ten files, also when it reloads`() async throws {
        let downloads = DownloadsModel(), page = page(trust(), downloads: downloads)
        var now = ContinuousClock.now
        page.now = { now }
        shelf.sites = [try #require(page.secureSite)]
        func saveTen() async {
            for _ in 0..<10 {
                let document = page.searchIdentity
                page.replacedDocument()
                #expect(page.searchIdentity != document)
                let result = await save("notes.csv", on: page)
                #expect(result.saved && result.question == nil)
            }
        }
        await saveTen()
        now += .seconds(599)
        #expect(await save("notes.csv", on: page, answer: "").question == .generatedDownload(remembers: true))
        // An answer starts a new count, and so does enough time.
        await saveTen()
        now += .seconds(600)
        #expect(await save("notes.csv", on: page).question == nil)
    }

    @Test func `Trust in one site or space says nothing about another`() async {
        let downloads = DownloadsModel()
        shelf.sites = ["other.example", "www.birds.example", "birds.example:8443"]
        #expect(await !save("notes.csv", on: page(trust(), downloads: downloads)).saved)
        let space = trust(), other = DownloadTrust()
        await space.prepare()
        await other.prepare()
        #expect(space.allows("other.example") && !other.allows("other.example"))
        #expect(!space.allows("example") && !space.allows("OTHER.example") && !space.allows("a.other.example"))
    }

    /// A page can go away while the choices load.
    @Test func `A decision for a page that is gone is refused`() async throws {
        let downloads = DownloadsModel()
        var gone = false
        let slow = DownloadTrust(read: {
            gone = true
            return ["birds.example"]
        })
        let page = page(slow, downloads: downloads)
        page.canAnswer = { !gone }
        let result = await save("notes.csv", on: page)
        #expect(!result.saved && result.question == nil)
    }

    @Test func `Choices that can’t be read trust nobody, and the next try reads again`() async throws {
        let downloads = DownloadsModel(), trust = trust(), page = page(trust, downloads: downloads)
        shelf.sites = [try #require(page.secureSite)]
        shelf.fails = true
        #expect(await save("notes.csv", on: page).question == .generatedDownload(remembers: false))
        #expect(!trust.ready && trust.sites.isEmpty)
        shelf.fails = false
        await trust.prepare()
        #expect(trust.ready && shelf.reads > 1)
    }

    @Test func `Trust begins only once it is saved and ends even if that fails`() async {
        let trust = trust()
        trust.set("early.example", allow: true)
        await trust.prepare()
        #expect(trust.sites.isEmpty && trust.isEmpty)
        shelf.fails = true
        trust.set("birds.example", allow: true)
        await trust.flush()
        #expect(!trust.allows("birds.example") && trust.failedSite == "birds.example")
        // A list says that it failed, even without a site.
        #expect(!trust.isEmpty)
        shelf.fails = false
        trust.set("birds.example", allow: true)
        await trust.flush()
        #expect(trust.allows("birds.example") && trust.failedSite == nil)
        shelf.fails = true
        trust.set("birds.example", allow: false)
        #expect(!trust.allows("birds.example"))
        await trust.flush()
        #expect(!trust.allows("birds.example") && trust.failedSite == "birds.example")
    }

    @Test func `A full list offers no more trust`() async {
        shelf.sites = Set((0..<DownloadTrust.limit).map { "site\($0).example" })
        let downloads = DownloadsModel(), trust = trust()
        let result = await save("notes.csv", on: page(trust, downloads: downloads), answer: PageQuestion.always)
        #expect(result.question == .generatedDownload(remembers: false))
        trust.set("more.example", allow: true)
        await trust.flush()
        #expect(!trust.allows("more.example") && shelf.sites.count == DownloadTrust.limit)
    }

    @Test(arguments: [
        "", "https://birds.example", "http://birds.example", "birds.example/", "birds.example/path",
        "birds.example:443",
        "name@example.com", "BIRDS.example", "birds.example?x", "birds.example#x", "birds .example", "*",
    ])
    func `Only an exact site can be stored`(site: String) async {
        #expect(!DownloadTrust.valid(site))
        let trust = trust()
        await trust.prepare()
        trust.set(site, allow: true)
        await trust.flush()
        #expect(trust.sites.isEmpty && shelf.sites.isEmpty)
        var space = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        space.downloadSites = [site]
        #expect(throws: (any Error).self) { try space.validate() }
    }

    @Test func `A saved space keeps its trust, and older or broken records grant none`() throws {
        var space = SpaceDetails(id: UUID(), name: "Reading", position: 0)
        space.downloadSites = ["birds.example", "shore.example:8443"]
        let data = try JSONEncoder().encode(space)
        #expect(try JSONDecoder().decode(SpaceDetails.self, from: data) == space)
        var fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["downloadSites"] = nil
        let older = try JSONSerialization.data(withJSONObject: fields)
        #expect(try JSONDecoder().decode(SpaceDetails.self, from: older).downloadSites.isEmpty)
        for broken: Any in [
            ["birds.example", "birds.example"], (0...DownloadTrust.limit).map { "site\($0).example" }, [1], "all",
        ] {
            fields["downloadSites"] = broken
            let value = try JSONSerialization.data(withJSONObject: fields)
            #expect(throws: (any Error).self) { try JSONDecoder().decode(SpaceDetails.self, from: value) }
        }
    }
}
