import AppKit
import Foundation
import Network
import Testing
import WebKit

@testable import Plume

/// Verifies what happens to open pages, passwords and waiting changes when proxy rules change.
@Suite(.timeLimit(.minutes(1))) @MainActor struct ProxyChangeTests {
    private let first = ProxyEndpoint(name: "First", host: "127.0.0.1", port: 9)
    private let second = ProxyEndpoint(name: "Second", host: "127.0.0.1", port: 10)

    private func controller(_ edit: (inout ProxyConfigurationSet) throws -> Void) rethrows -> ProxyController {
        var rules = ProxyConfigurationSet()
        rules.endpoints = [first, second]
        try edit(&rules)
        return ProxyController(initial: rules)
    }

    private func controller() -> ProxyController { controller { _ in } }

    private func openPage(_ controller: ProxyController, space: UUID?) async throws -> (
        WebKitPage, WKWebView, WebKitStorage
    ) {
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: space) { _ in true }
        let address = try #require(AddressInput.destination("https://tern.example/nest"))
        let page = WebKitPage(
            storage: storage, restoration: PageRestoration(address: address), simulated: "<title>Tern</title>")
        let view = try #require(page.open { _ in } as? WKWebView)
        while view.isLoading || view.title != "Tern" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(page.live)
        return (page, view, storage)
    }

    private func waitForBlank(_ view: WKWebView) async throws {
        while view.isLoading || view.title == "Tern" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(view.url?.host() == nil)
    }

    // MARK: Open pages

    @Test(.timeLimit(.minutes(1)))
    func `The kill switch ends an open document and its connections`() async throws {
        let controller = controller()
        let (page, view, storage) = try await openPage(controller, space: UUID())
        defer { page.close() }
        page.status.reopen = { _ in
            Issue.record("Nothing may open again while the kill switch is on.")
            return true
        }
        await controller.setManualKillSwitch(true)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.manualKillSwitch))
        #expect(page.status.retryAddress?.url.absoluteString == "https://tern.example/nest")
        #expect(!page.live)
        try await waitForBlank(view)
        #expect(storage.proxy?.restrictPeers == true)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func `A new route replaces an open page or blocks it`(replaceable: Bool) async throws {
        let controller = controller()
        let space = UUID()
        let (page, view, _) = try await openPage(controller, space: space)
        defer { page.close() }
        var next: PageRestoration?
        page.status.reopen = {
            next = $0
            return replaceable
        }
        #expect(
            await controller.addRules(from: "other.example", action: .proxy(first.id), scope: .space(space)).added == 1)
        #expect(next?.address?.url.absoluteString == "https://tern.example/nest")
        #expect(page.status.failure == (replaceable ? nil : .proxyBlocked))
        if !replaceable { #expect(page.status.proxyDecision == .blocked(.routeChanged)) }
        try await waitForBlank(view)
    }

    @Test(.timeLimit(.minutes(1)))
    func `Rules of another space leave a page alone`() async throws {
        let controller = controller()
        let (page, view, storage) = try await openPage(controller, space: UUID())
        defer { page.close() }
        page.status.reopen = { _ in
            Issue.record("The page keeps its route.")
            return true
        }
        #expect(await controller.addRules(from: "other.example", action: .block, scope: .space(UUID())).added == 1)
        #expect(page.live)
        #expect(view.title == "Tern")
        withExtendedLifetime(storage) {}
    }

    @Test func `Only the visible tab loads again after a route change`() async throws {
        let visible = try #require(AddressInput.destination("https://tern.example/"))
        let hidden = try #require(AddressInput.destination("https://plover.example/"))
        var made: [(PageRestoration, FakeTabPage)] = []
        let tabs = TabsModel(store: FakeTabStore(), usesStartPage: true) { request in
            let page = FakeTabPage()
            made.append((request, page))
            return page
        }
        await tabs.restore(UUID())
        defer { tabs.shutdown() }
        _ = try #require(tabs.openTab(hidden, selecting: true))
        _ = try #require(tabs.openTab(visible, selecting: true))
        try #require(made.count == 2)
        for (request, page) in made { page.navigation.location = .web(try #require(request.address), secure: true) }
        let (back, front) = (made[0].1, made[1].1)
        front.draft = "unsent"
        #expect(back.navigation.reopen?(PageRestoration(address: hidden, engine: .webKit)) == true)
        #expect(front.navigation.reopen?(PageRestoration(address: visible)) == true)
        #expect(back.closed && front.closed)
        #expect(made.count == 3)
        #expect(made[2].0.address == visible)
        #expect(tabs.current?.draft == "unsent")
        let tab = try #require(tabs.session.tabs.first { $0.address == hidden })
        #expect(tab.state == .asleep)
        tabs.select(tab.id)
        #expect(made.last?.0.address == hidden)
        #expect(made.last?.0.engine == .webKit)
        // A page that a tab no longer owns can't replace anything.
        #expect(front.navigation.reopen?(PageRestoration(address: visible)) == false)
    }

    // MARK: Changes that wait

    @Test func `A change that reloads pages waits for an answer`() async throws {
        let controller = controller()
        _ = controller.addObserver(interrupts: { $0.globalRules.isEmpty ? 0 : 3 }) {}
        controller.canAsk(true)
        // Answers whatever still waits when the test ends early.
        defer { controller.canAsk(false) }
        for answer in [false, true] {
            let change = Task { await controller.addRules(from: "a.example", action: .block, scope: .global).added }
            try await settle { controller.interruption != nil }
            #expect(controller.interruption == 3)
            #expect(controller.busy)
            #expect(controller.configuration.globalRules.isEmpty)
            controller.answerInterruption(answer)
            #expect(await change.value == (answer ? 1 : 0))
            #expect(controller.interruption == nil)
        }
        #expect(controller.configuration.globalRules.count == 1)
    }

    @Test func `Closing the window or arming the kill switch cancels a waiting change`() async throws {
        let controller = controller()
        _ = controller.addObserver(interrupts: { _ in 1 }) {}
        controller.canAsk(true)
        defer { controller.canAsk(false) }
        let first = Task { await controller.addRules(from: "a.example", action: .direct, scope: .global).added }
        try await settle { controller.interruption != nil }
        controller.canAsk(false)
        #expect(await first.value == 0)
        controller.canAsk(true)
        let second = Task { await controller.addRules(from: "b.example", action: .direct, scope: .global).added }
        try await settle { controller.interruption != nil }
        #expect(await controller.setManualKillSwitch(true))
        #expect(await second.value == 0)
        #expect(controller.closed)
        #expect(controller.configuration.globalRules.isEmpty)
    }

    @Test func `The kill switch works before and without a save`() async throws {
        let store = SlowProxyStore()
        // A save that nobody answered must not outlive a test that ended early.
        defer { store.finish(failing: true) }
        let controller = ProxyController(store: store)
        await controller.load()
        // Another change is still being saved.
        let change = Task { await controller.addRules(from: "a.example", action: .direct, scope: .global).added }
        try await settle { store.waiting != nil }
        let arming = Task { await controller.setManualKillSwitch(true) }
        try await settle { controller.configuration.manualKillSwitch }
        #expect(controller.closed)
        #expect(controller.decision(forAuthority: "a.example", spaceID: nil) == .blocked(.manualKillSwitch))
        store.finish(failing: false)
        #expect(await change.value == 1)
        #expect(controller.closed, "Finishing the older change can't disarm the switch.")
        try await settle { store.waiting != nil }
        store.finish(failing: true)
        #expect(await arming.value == false)
        #expect(controller.saveFailed)
        #expect(controller.closed)
    }

    @Test func `The armed state waits for every engine`() async throws {
        let controller = controller()
        let (answers, reply) = AsyncStream.makeStream(of: Void.self)
        controller.confirm { for await _ in answers { break } }
        #expect(controller.settling)
        reply.yield()
        try await settle { !controller.settling }
    }

    // MARK: Servers and passwords

    @Test func `A space receives only the passwords of its own servers`() async throws {
        let vault = FakeProxyCredentials()
        let controller = ProxyController(credentials: vault)
        let (work, home) = (UUID(), UUID())
        #expect(await controller.addEndpoint(first, credential: ProxyCredential(username: "w", password: "1")))
        #expect(await controller.addEndpoint(second, credential: ProxyCredential(username: "h", password: "2")))
        await controller.setSpacePolicy(mode: .allTraffic, defaultEndpointID: first.id, for: work)
        #expect(await controller.addRules(from: "b.example", action: .proxy(second.id), scope: .space(home)).added == 1)
        #expect(controller.activeEndpointCredentials(for: work).map(\.credential.username) == ["w"])
        #expect(controller.activeEndpointCredentials(for: home).map(\.credential.username) == ["h"])
        #expect(controller.activeEndpointCredentials(for: nil).isEmpty)
        // Removing a server also removes passwords that nothing names.
        vault.saved[UUID()] = ProxyCredential(username: "orphan", password: "3")
        #expect(await controller.removeEndpoint(first.id))
        #expect(vault.saved.values.map(\.username) == ["h"])
    }

    @Test func `A server that could not be saved leaves no password behind`() async throws {
        let vault = FakeProxyCredentials()
        let store = SlowProxyStore()
        // A save that nobody answered must not outlive a test that ended early.
        defer { store.finish(failing: true) }
        let controller = ProxyController(store: store, credentials: vault)
        await controller.load()
        let adding = Task {
            await controller.addEndpoint(first, credential: ProxyCredential(username: "w", password: "1"))
        }
        try await settle { store.waiting != nil }
        #expect(vault.saved.count == 1)
        store.finish(failing: true)
        #expect(await adding.value == false)
        #expect(vault.saved.isEmpty)
    }

    @Test func `Nothing checks a server while the kill switch is on`() async throws {
        let controller = controller()
        controller.fixtureProbe = { _ in
            Issue.record("The kill switch covers proxy servers too.")
            return .reachable(milliseconds: 1)
        }
        await controller.setManualKillSwitch(true)
        #expect(await controller.probeEndpoint(first.id) == .blocked)
        #expect(controller.probeStates[first.id] == .blocked)
        // The switch itself decides what Settings says, not an old answer.
        await controller.setManualKillSwitch(false)
        controller.fixtureProbe = { _ in .unreachable }
        #expect(controller.probeStates[first.id] == nil)
        #expect(await controller.probeEndpoint(first.id) == .unreachable)
    }

    @Test func `Too many named hosts stop at the limit instead of leaking`() throws {
        let controller = try controller {
            $0.globalRules = [try #require(ProxyRule(rawPattern: ".internal", action: .proxy(first.id)))]
        }
        let bridge = WebKitProxyBridge(controller: controller, spaceID: nil)
        for index in 0..<300 {
            let url = try #require(URL(string: "https://h\(index).internal.example/"))
            #expect(bridge.openRoute(to: url, controller.decision(for: url, spaceID: nil)) == (index < 256))
        }
        let known = try #require(URL(string: "https://h7.internal.example/again"))
        #expect(bridge.openRoute(to: known, controller.decision(for: known, spaceID: nil)))
    }

    @Test(arguments: [
        ("github.com/other", ProxyRuleAction.block, true), ("/releases", .block, true), ("/releases", .direct, false),
        ("github.com/other", .direct, false), ("gitlab.example/other", .block, false),
    ])
    func `Automatic downloads stop only for a path rule that could apply`(
        pattern: String, action: ProxyRuleAction, stops: Bool
    ) throws {
        let controller = try controller {
            $0.globalRules = [try #require(ProxyRule(rawPattern: pattern, action: action))]
        }
        #expect((controller.updateRoute() == nil) == stops)
    }

    @Test func `A path that uses a proxy takes automatic downloads along`() throws {
        let named = try controller {
            $0.globalRules = [
                try #require(ProxyRule(rawPattern: "github.com/other", action: .proxy(first.id))),
                try #require(ProxyRule(rawPattern: "githubusercontent.com", action: .proxy(first.id))),
            ]
        }
        #expect(named.updateRoute()?.count == 1)
        let anywhere = try controller {
            $0.globalRules = [try #require(ProxyRule(rawPattern: "/releases", action: .proxy(first.id)))]
        }
        #expect(anywhere.updateRoute() == nil)
    }
}

/// Holds each save until the test lets it finish.
private final class SlowProxyStore: ProxyStore {
    private(set) var waiting: CheckedContinuation<Void, any Error>?

    func load() async throws -> ProxyConfigurationSet? { nil }

    func save(_ configuration: ProxyConfigurationSet) async throws {
        try await withCheckedThrowingContinuation { waiting = $0 }
    }

    func finish(failing: Bool) {
        let held = waiting
        waiting = nil
        if failing { held?.resume(throwing: LocalStorage.Failure.invalid) } else { held?.resume() }
    }
}

/// Keeps proxy passwords in memory.
private final class FakeProxyCredentials: ProxyCredentialStore {
    var saved: [UUID: ProxyCredential] = [:]
    func credential(for id: UUID) -> ProxyCredential? { saved[id] }
    func save(_ credential: ProxyCredential, for id: UUID) throws { saved[id] = credential }
    func remove(for id: UUID) { saved[id] = nil }
    func removeAll(except ids: Set<UUID>) { saved = saved.filter { ids.contains($0.key) } }
}
