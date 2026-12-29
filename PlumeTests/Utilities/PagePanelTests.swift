import Foundation
import Testing
@testable import Plume

/// Checks native decisions without contacting a website.
@MainActor struct PagePanelTests {
    @Test(arguments: ["accept", "deny", "cancel", "replace"])
    func generatedDownloadDecision(action: String) async throws {
        let page = FakePage.website().navigation
        let downloads = DownloadsModel()
        let other = DownloadsModel()
        page.downloads = downloads
        page.canAnswer = { true }
        let pending = Task { await page.confirmGeneratedDownload() }
        defer { pending.cancel() }
        let limit = ContinuousClock.now + .seconds(2)
        while page.panels.question == nil && .now < limit { await Task.yield() }
        let item = try #require(page.panels.question)
        #expect(item.kind == .generatedDownload(remembers: false))
        #expect(await !page.confirmGeneratedDownload())
        if action == "replace" { page.downloads = other }
        if action == "cancel" {
            pending.cancel()
        } else {
            page.panels.finish(item, value: action == "deny" ? nil : "")
        }
        let approved = await pending.value
        #expect(approved == (action == "accept"))
        #expect(page.panels.question == nil)
    }

    @Test func `A site permission alone never opens a tab and a click is single use`() throws {
        let page = FakePage.website().navigation
        let site = try #require(page.secureSite)
        let panels = page.panels
        let url = try #require(URL(string: "https://notes.example/path"))
        panels.offer(from: site, url: url)
        let item = try #require(panels.popup)
        page.canAnswer = { true }
        #expect(panels.take(item, on: page) == nil)
        panels.permit("other.example")
        #expect(panels.take(item, on: page) == nil)
        panels.permit(site)
        panels.offer(from: site, url: URL(string: "https://different.example"))
        #expect(panels.popup == item)
        page.canAnswer = { false }
        #expect(panels.take(item, on: page) == nil)
        page.canAnswer = { true }
        #expect(panels.take(item, on: page)?.url == url)
        #expect(panels.take(item, on: page) == nil)
    }

    @Test(arguments: [
        "http://birds.example", "https://fake.example" + "@" + "birds.example", "file:///tmp/", "javascript:void(0)",
        "data:text/plain,hello",
    ])
    func `A popup cannot disguise its destination`(value: String) {
        let panels = PagePanels()
        panels.offer(from: "birds.example", url: URL(string: value))
        #expect(panels.popup == nil)
    }

    @Test(arguments: [
        ("reader:pa:ss", "reader", "pa:ss"), ("reader:", "reader", ""), (":secret", nil, nil), ("reader", nil, nil),
        (nil, nil, nil), (String(repeating: "a", count: 257) + ":x", nil, nil),
    ])
    func `A sign-in answer has one bounded name and password`(answer: String?, user: String?, password: String?) {
        let login = PageQuestion.login(answer)
        #expect(login?.user == user && login?.password == password)
    }

    @Test func `A burst of alerts cannot queue or reuse a decision`() throws {
        let page = PageNavigation()
        let panels = page.panels
        var answers: [String?] = []
        panels.ask(site: "birds.example", kind: .alert, message: "\u{202e}x\n" + String(repeating: "a", count: 5000)) {
            answers.append($0)
        }
        let item = try #require(panels.question)
        #expect(item.message.hasPrefix(" x "))
        #expect(item.message.unicodeScalars.count == 512)
        var declined = 0
        for _ in 0..<10000 {
            panels.ask(site: item.site, kind: .confirm, message: "") { if $0 == nil { declined += 1 } }
        }
        #expect(declined == 10000)
        panels.finish(item, value: "yes")
        panels.finish(item, value: "twice")
        panels.ask(site: item.site, kind: .alert, message: "") { answers.append($0) }
        #expect(answers == ["yes", nil])
        panels.ask(site: item.site, kind: .leave, message: "") { answers.append($0) }
        page.reset()
        #expect(answers == ["yes", nil, nil])
        #expect(panels.question == nil)
    }
}
