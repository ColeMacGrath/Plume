import Foundation
import Network
import Synchronization
import Testing

@testable import Plume

/// Interrupts installations, updates and removals, and checks what the next start would load.
///
/// No network or engine.
struct ChromeStoreStateTests {
    /// Plays the store and the engine.
    private final class Service {
        var answers: [String: ChromeUpdates.Verdict] = [:]
        var packages: [String: ChromeStore.Item] = [:]
        var asked = 0
        var fetched: [String] = []
        var restarts = 0
        var removed: [String] = []
        var installs = true
        var uninstalls = true
        var fails = false
        /// Runs before an answer arrives.
        var duringCheck: () async -> Void = {}
        /// Runs while the engine copies files.
        var duringInstall: () async -> Void = {}
    }

    private let first = String(repeating: "abcdefgh", count: 4)
    private let second = String(repeating: "ponmlkji", count: 4)
    private let third = String(repeating: "ccccdddd", count: 4)
    private let service = Service()
    private let folder = URL.temporaryDirectory.appending(path: "Store-" + UUID().uuidString)
    private let defaults: UserDefaults
    private let suite = "ChromeStoreState-" + UUID().uuidString

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func details(
        _ id: String, _ name: String, version: String = "1", permissions: [String] = [], optional: [String] = [],
        sites: [String] = []
    ) -> ChromeExtension {
        var details = ChromeExtension(
            id: id, name: name, version: version, summary: "", permissions: permissions, sites: [], popup: nil,
            options: nil, icon: nil)
        details.optionalPermissions = optional
        details.optionalSites = sites
        return details
    }

    private func item(_ details: ChromeExtension, digest: String, enabled: Bool = true) -> ChromeStore.Item {
        var item = ChromeStore.Item(details: details)
        item.digest = digest
        item.choice.enabled = enabled
        return item
    }

    private func source() -> ChromeStore.Source {
        let service = service
        return ChromeStore.Source(
            defaults: defaults,
            check: { _, _ in try await Self.check(service) },
            fetch: { id, _, _ in try await Self.fetch(id, service) },
            install: { _, _ in
                await service.duringInstall()
                return service.installs
            },
            uninstall: { id in
                service.removed.append(id)
                return service.uninstalls
            },
            choose: { _, _ in }, restart: { service.restarts += 1 }, restartAndWait: { service.restarts += 1 })
    }

    private static func check(_ service: Service) async throws -> [String: ChromeUpdates.Verdict] {
        service.asked += 1
        await service.duringCheck()
        if service.fails { throw URLError(.notConnectedToInternet) }
        return service.answers
    }

    private static func fetch(_ id: String, _ service: Service) async throws -> ChromeStore.Ready {
        service.fetched.append(id)
        guard let item = service.packages[id] else { throw URLError(.badServerResponse) }
        return ChromeStore.Ready(item: item, workspace: .temporaryDirectory.appending(path: UUID().uuidString))
    }

    private func open(_ items: [ChromeStore.Item]? = nil) throws -> ChromeStore {
        if let items {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(items).write(to: folder.appending(path: "Installed.json"))
        }
        return ChromeStore(folder: folder, tabs: ChromeTabs(), source: source())
    }

    private func lock(_ locked: Bool) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: locked ? 0o500 : 0o700], ofItemAtPath: folder.path(percentEncoded: false))
    }

    private func finish() {
        try? lock(false)
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Withdrawal

    @Test(arguments: [ChromeStore.Withdrawal.harmful, .removed])
    func `A withdrawn extension stays off when the list can’t be saved`(reason: ChromeStore.Withdrawal) async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        try lock(true)
        #expect(await !store.withdraw([first: reason]))
        #expect(store.approvals.isEmpty && store.revoked == [first: reason])
        #expect(service.restarts == 1)

        // The list on disk still says that it is on.
        let next = try open()
        #expect(next.approvals.isEmpty && next.withdrawn.map(\.id) == [first])
        await #expect(throws: ChromeStore.Refusal.unavailable) { try await next.setEnabled(first, true) }

        try lock(false)
        #expect(await next.retry())
        #expect(next.revoked.isEmpty)
        let last = try open()
        #expect(last.approvals.isEmpty && last.withdrawn.isEmpty)
        #expect(last.items.first?.withdrawal == reason)
        if reason == .harmful {
            await #expect(throws: ChromeStore.Refusal.unavailable) { try await last.setEnabled(first, true) }
        } else {
            try await last.setEnabled(first, true)
            #expect(last.approvals.count == 1)
        }
    }

    @Test func `The day of the last check counts only once its result is saved`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.answers = [first: .withdrawn(.harmful)]
        try lock(true)
        store.update(proxy: nil)
        await store.refresh?.value
        #expect(defaults.object(forKey: "chromeStore.checked") == nil)
        #expect(store.approvals.isEmpty)
    }

    @Test func `A waiting update can’t bring back a withdrawn extension`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.answers = [first: .offered("2")]
        service.packages[first] = item(details(first, "Fern", version: "2"), digest: "two")
        service.duringInstall = { await store.withdraw([first: .harmful]) }
        store.update(proxy: nil)
        await store.refresh?.value
        #expect(store.approvals.isEmpty)
        #expect(try open().approvals.isEmpty)
    }

    @Test func `A damaged record is off, and a harmful one stays off whatever its switch says`() throws {
        defer { finish() }
        func read(_ rest: String) throws -> ChromeStore.Item {
            let details =
                #""details": {"id": "\#(first)", "name": "Fern", "version": "1", "summary": "", "sites": [], "permissions": []}"#
            return try JSONDecoder().decode(ChromeStore.Item.self, from: Data("{\(details)\(rest)}".utf8))
        }
        #expect(try read("").choice.enabled)
        #expect(try !read(#", "form": 3"#).choice.enabled)
        #expect(try !read(#", "form": 3, "choice": []"#).choice.enabled)
        #expect(try !read(#", "form": 3, "choice": null"#).choice.enabled)
        #expect(try !read(#", "form": 3, "choice": {"enabled": "yes"}"#).choice.enabled)
        #expect(try read(#", "form": 3, "choice": {"enabled": true}"#).choice.enabled)
        #expect(try read(#", "form": 3, "choice": {}, "withdrawal": "new word""#).withdrawal == .harmful)
        #expect(try read(#", "form": 3, "choice": {}, "withdrawal": null"#).withdrawal == nil)
        var harmful = item(details(first, "Fern"), digest: "one")
        harmful.withdrawal = .harmful
        #expect(try open([harmful]).approvals.isEmpty)
    }

    // MARK: Updates

    @Test(arguments: [true, false])
    func `An update finds its extension again after others came and went`(installs: Bool) async throws {
        defer { finish() }
        let store = try open([
            item(details(first, "Alder"), digest: "a"), item(details(second, "Birch"), digest: "b"),
            item(details(third, "Cedar"), digest: "c"),
        ])
        service.installs = installs
        service.answers = [first: .current, second: .offered("2"), third: .current]
        service.packages[second] = item(details(second, "Birch", version: "2"), digest: "b2")
        service.duringInstall = { #expect(await store.remove(first)) }
        store.update(proxy: nil)
        await store.refresh?.value
        #expect(store.items.map(\.id) == [second, third])
        #expect(store.items.map(\.digest) == ["b", "c"])
        #expect(store.items.map(\.nextDigest) == [installs ? "b2" : nil, nil])
        #expect(store.items.last?.next == nil && store.items.last?.details.name == "Cedar")
        #expect(try open().approvals == store.approvals)
    }

    @Test func `An update with less optional access takes the rest back`() async throws {
        defer { finish() }
        let sites = ["https://a.example/*", "https://b.example/*"]
        var old = item(details(first, "Fern", optional: ["downloads", "history"], sites: sites), digest: "one")
        old.choice.permissions = ["downloads", "history"]
        old.choice.origins = sites
        let next = details(first, "Fern", version: "2", optional: ["downloads", "tabs"], sites: [sites[1]])
        old.next = next
        old.nextDigest = "two"
        let store = try open([old])
        let versions = try #require(store.approvals.first?.versions)
        #expect(versions.map(\.digest) == ["one", "two"])
        #expect(versions.map(\.choice.permissions) == [["downloads", "history"], ["downloads"]])
        #expect(versions.map(\.choice.origins) == [sites, [sites[1]]])
        store.engineStarted(running: [first: "two"], scripting: [])
        #expect(store.items.first?.current.sites == [sites[1]])
        #expect(store.items.first?.choice.permissions == ["downloads"])
        // What the old version had can’t block what the new one may ask for.
        try await store.setAccess(first, permissions: ["downloads", "tabs"], origins: [sites[1]])
    }

    @Test func `A version that wants more waits, and asks the store only once`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.answers = [first: .offered("2")]
        service.packages[first] = item(details(first, "Fern", version: "2", permissions: ["history"]), digest: "two")
        store.update(proxy: nil, now: .now)
        await store.refresh?.value
        #expect(store.items.first?.offer == "2" && store.items.first?.next == nil)
        store.update(proxy: nil, now: .now + 90_000)
        await store.refresh?.value
        #expect(service.asked == 2 && service.fetched == [first])

        // Reviewing it keeps the approved version until Chromium has started with the new one.
        store.request(first, proxy: nil)
        try await wait { if case .review = store.phase { true } else { false } }
        store.cancel()
        #expect(store.items.first?.offer == "2" && store.approvals.first?.versions.count == 1)
        store.request(first, proxy: nil)
        try await wait { if case .review = store.phase { true } else { false } }
        store.add()
        try await wait { store.phase == .idle }
        #expect(store.approvals.first?.versions.map(\.digest) == ["one", "two"])
        #expect(store.items.first?.details.version == "1" && store.items.first?.offer == nil)
    }

    @Test func `A failing store is asked less and less often`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.fails = true
        let start = Date.now
        for minute in 0..<120 {
            store.update(proxy: nil, now: start + Double(minute) * 60)
            await store.refresh?.value
        }
        // At once, after 10, 20 and 40 minutes more.
        #expect(service.asked == 4)
        service.fails = false
        service.answers = [:]
        store.update(proxy: nil, now: start + 40_000)
        await store.refresh?.value
        #expect(defaults.object(forKey: "chromeStore.checked") == nil)
        service.answers = [first: .current]
        store.update(proxy: nil, now: start + 80_000)
        await store.refresh?.value
        #expect(defaults.object(forKey: "chromeStore.checked") != nil)
    }

    /// The first answer comes over a route that stops counting before it arrives.
    @Test func `A proxy change stops an update between its requests`() async throws {
        defer { finish() }
        let proxy = ProxyController()
        await proxy.load()
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.answers = [first: .offered("2")]
        service.packages[first] = item(details(first, "Fern", version: "2"), digest: "two")
        service.duringCheck = { _ = await proxy.setManualKillSwitch(true) }
        store.update(proxy: proxy)
        await store.refresh?.value
        #expect(service.asked == 1 && service.fetched.isEmpty)
        #expect(store.items.first?.next == nil && defaults.object(forKey: "chromeStore.checked") == nil)
        store.update(proxy: proxy)
        #expect(store.paused && service.asked == 1)
        _ = await proxy.setManualKillSwitch(false)
        service.duringCheck = {}
        store.update(proxy: proxy)
        await store.refresh?.value
        #expect(store.items.first?.next?.version == "2")
    }

    // MARK: Removal

    @Test func `A removal that Chromium doesn’t confirm stays off and finishes later`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        service.uninstalls = false
        #expect(await !store.remove(first))
        #expect(store.approvals.isEmpty && store.items.first?.removing == true)
        let next = try open()
        #expect(next.approvals.isEmpty && next.items.first?.removing == true)
        await #expect(throws: ChromeStore.Refusal.unavailable) { try await next.setEnabled(first, true) }
        service.uninstalls = true
        next.engineStarted(running: [:], scripting: [])
        try await wait { next.items.isEmpty }
        #expect(try open().items.isEmpty)
    }

    @Test func `A removal that can’t be saved changes nothing`() async throws {
        defer { finish() }
        let store = try open([item(details(first, "Fern"), digest: "one")])
        try lock(true)
        #expect(await !store.remove(first))
        #expect(service.removed.isEmpty && store.approvals.count == 1)
        #expect(store.items.first?.removing == false)
    }

    // MARK: Files

    @Test func `A list that can’t be read is kept, and nothing replaces it`() async throws {
        defer { finish() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Installed.json")
        let damaged = Data("[{".utf8)
        try damaged.write(to: file)
        let store = try open()
        #expect(store.unreadable && store.approvals.isEmpty)
        #expect(await !store.retry())
        store.request(first, proxy: nil)
        #expect(store.phase == .failed(.storage))
        #expect(try Data(contentsOf: file) == damaged)
        #expect(await store.startOver())
        #expect(!store.unreadable)
        #expect(await store.retry())
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(kept.contains { (try? Data(contentsOf: $0)) == damaged })
    }

    /// Forty-eight icons of the largest size alone would pass the limit of the list.
    @Test func `Icons never fill the list`() async throws {
        defer { finish() }
        let icon = Data(count: ChromeStoreDisk.iconLimit)
        let letters = Array("abcdefghijklmnop")
        let ids = (0..<50).map {
            String(repeating: letters[$0 / 16], count: 16) + String(repeating: letters[$0 % 16], count: 16)
        }
        // As an earlier Plume saved it, with the icon inside.
        var old = try JSONEncoder().encode(item(details(ids[0], "Fern"), digest: "one"))
        old.removeLast()
        old += Data(#","icon":"\#(icon.base64EncodedString())"}"#.utf8)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "Installed.json")
        try (Data("[".utf8) + old + Data("]".utf8)).write(to: file)
        let store = try open()
        try await wait { (try? Data(contentsOf: file).count).map { $0 < 4096 } == true }
        #expect(store.items.first?.icon == icon)
        let disk = ChromeStoreDisk(folder: folder)
        for id in ids { await disk.keep(icon, for: id) }
        try await disk.save(ids.map { item(details($0, "Fern"), digest: "one") })
        #expect(try Data(contentsOf: file).count < 65_536)
        let next = try open()
        #expect(next.items.count == 50)
        try await wait { next.items.allSatisfy { $0.icon == icon } }
    }

    @Test func `The engine’s limit is known before anything is saved`() async throws {
        defer { finish() }
        let letters = Array("abcdefghijklmnop")
        let items = (0...ChromeApproval.limit).map { number in
            let id =
                String(repeating: letters[number / 256], count: 30) + String(letters[number / 16 % 16])
                + String(letters[number % 16])
            return item(details(id, "Fern \(number)"), digest: "one", enabled: number < ChromeApproval.limit)
        }
        let store = try open(items)
        #expect(store.approvals.count == ChromeApproval.limit)
        let last = try #require(items.last?.id)
        await #expect(throws: ChromeStore.Refusal.full) { try await store.setEnabled(last, true) }
        #expect(store.approvals.count == ChromeApproval.limit)
        try await store.setEnabled(items[0].id, false)
        try await store.setEnabled(last, true)
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }
}
