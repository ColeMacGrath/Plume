import Foundation
import Testing

@testable import Plume

/// Checks what an extension can learn and do through Plume, without Chromium.
struct ChromeTabsTests {
    private final class Window: ChromeWindow {
        var pages: [PageNavigation] = []
        var visiblePage: PageNavigation?
        var visited: [WebAddress?] = []
        func place(of page: PageNavigation) -> (index: Int, pinned: Bool)? {
            pages.firstIndex { $0 === page }.map { ($0, false) }
        }
        func openTab(_ address: WebAddress?, selecting: Bool) -> Bool {
            visited.append(address)
            return true
        }
        func show(_ page: PageNavigation) { visiblePage = page }
        func close(_ page: PageNavigation) { pages.removeAll { $0 === page } }
        func openPage(_ path: String, of extension: ChromeExtension) -> Bool { true }
    }

    private let id = String(repeating: "abcdefgh", count: 4)
    private let tabs = ChromeTabs()
    private let window = Window()
    private let page = PageNavigation()

    private func start(_ permissions: [String], sites: [String] = []) throws -> ChromeExtension {
        let details = ChromeExtension(
            id: id, name: "Garden", version: "1", summary: "", permissions: permissions, sites: sites, popup: nil,
            options: nil, icon: nil)
        tabs.find = { $0 == details.id ? details : nil }
        let identity = UUID()
        window.pages = [page]
        window.visiblePage = page
        tabs.register(window, id: identity)
        tabs.opened(page, id: 7, window: identity, space: "home") { _ in }
        tabs.changed(page, url: URL(string: "https://a.example/x"), title: "Fern", loading: false)
        return details
    }

    private func ask(_ method: String, _ values: [Any] = [], space: String = "home") async throws -> [String: Any] {
        let reply = await tabs.answer(method, try JSONSerialization.data(withJSONObject: values), from: id, in: space)
        return try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    private func seen(space: String = "home") async throws -> [[String: Any]] {
        let value = try #require(try await ask("tabs", space: space)["value"] as? [String: Any])
        return try #require(value["tabs"] as? [[String: Any]])
    }

    @Test func `Addresses and titles need access`() async throws {
        _ = try start(["storage"])
        #expect(try await seen().map { $0["id"] as? Int } == [7])
        #expect(try await seen().allSatisfy { $0["url"] == nil && $0["title"] == nil })
        _ = try start(["tabs"])
        #expect(try await seen().first?["url"] as? String == "https://a.example/x")
        _ = try start([], sites: ["https://a.example/*"])
        #expect(try await seen().first?["title"] as? String == "Fern")
        _ = try start([], sites: ["https://b.example/*"])
        #expect(try await seen().first?["title"] == nil)
    }

    @Test func `A click gives access to that site only`() async throws {
        let details = try start(["activeTab"])
        #expect(try await seen().first?["url"] == nil)
        tabs.click(details, on: page)
        #expect(try await seen().first?["url"] as? String == "https://a.example/x")
        tabs.changed(page, url: URL(string: "https://b.example/"), title: "Moss", loading: false)
        #expect(try await seen().first?["url"] == nil)
    }

    @Test func `Another space’s tabs stay unknown`() async throws {
        _ = try start(["tabs"])
        #expect(try await seen(space: "work").isEmpty)
        #expect(try await ask("tabs.remove", [[7]], space: "work")["error"] != nil)
        #expect(window.pages.count == 1)
    }

    @Test func `Only websites open, and not without end`() async throws {
        _ = try start([])
        for address in ["file:///etc/hosts", "javascript:alert(1)", "chrome://settings/"] {
            #expect(try await ask("tabs.create", [address, true])["error"] != nil)
        }
        #expect(window.visited.isEmpty)
        for _ in 0..<40 { _ = try await ask("tabs.create", ["https://a.example/", true]) }
        #expect(window.visited.count == 20)
    }

    @Test func `A new extension hears once about pages that loaded before it started`() async throws {
        _ = try start(["tabs"])
        var events: [[String: Any]] = []
        tabs.deliver = { _, space, data in
            #expect(space == "home")
            if let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { events.append(event) }
        }
        _ = try await ask("listen", ["worker", ["tabs.onUpdated"]])
        _ = try await ask("listen", ["worker", ["tabs.onUpdated"]])
        _ = try await ask("listen", ["worker", ["tabs.onUpdated", "tabs.onRemoved"]])
        #expect(events.count == 1)
        #expect(events.first?["plume"] as? String == "tabs.onUpdated")
        #expect((events.first?["values"] as? [Any])?.first as? Int == 7)
    }

    @Test func `Unknown callers and functions are refused`() async throws {
        _ = try start(["tabs"])
        #expect(try await ask("tabs.captureVisibleTab")["error"] != nil)
        #expect(try await ask("contextMenus.create", [["id": "a", "title": "A"]])["error"] != nil)
        tabs.find = { _ in nil }
        #expect(try await ask("tabs")["error"] != nil)
    }
}
