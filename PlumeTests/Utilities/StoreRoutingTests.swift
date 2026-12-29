#if PLUME_STORE && os(macOS)
    import Foundation
    import Testing
    @testable import Plume

    /// Proxy rules saved by the version from the website must never be dropped in silence.
    @MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct StoreRoutingTests {
        private let rules = "proxy.policy.v1"
        private let suite = "store-routing-" + UUID().uuidString
        private let page = URL(filePath: "/offline")

        /// Removes what one test leaves in this test app’s own Keychain names.
        private func clean(_ defaults: UserDefaults) throws {
            defaults.removePersistentDomain(forName: suite)
            try DecisionReceipt.remove(rules)
            try DecisionReceipt.remove("switch.store.direct")
        }

        @Test func `Without saved rules every page connects directly`() throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            try clean(defaults)
            defer { #expect(throws: Never.self) { try clean(defaults) } }
            let controller = ProxyController(defaults: defaults)
            #expect(!controller.closed && controller.allowsCloud)
            #expect(controller.decision(for: page, spaceID: nil) == .direct)
        }

        @Test func `Saved rules hold everything until the person decides once`() async throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            try clean(defaults)
            defer { #expect(throws: Never.self) { try clean(defaults) } }
            let saved = Data([1, 2, 3])
            defaults.set(saved, forKey: rules)
            let controller = ProxyController(defaults: defaults)
            let bridge = WebKitProxyBridge(controller: controller, spaceID: UUID())
            #expect(controller.closed && !controller.allowsCloud)
            #expect(controller.decision(for: page, spaceID: nil).isFailClosed)
            #expect(bridge.lockedOut && bridge.restrictPeers && !bridge.allowsDownloads)
            #expect(bridge.classifyFailure(for: page, error: URLError(.timedOut)) == .proxyBlocked)
            var runs = 0
            let sync = SyncModel { runs += 1 }
            sync.enable(true)
            try await settle { !sync.running }
            #expect(runs == 1)
            sync.observeRouting(controller)
            sync.refresh()
            #expect(sync.pausedForProxy && !sync.running && runs == 1)
            var opened = 0
            let token = controller.addObserver { opened += 1 }
            let revision = controller.revision
            controller.browseDirectly()
            controller.browseDirectly()
            #expect(!controller.closed && opened == 1 && controller.revision == revision + 1)
            #expect(!sync.pausedForProxy && !bridge.lockedOut && bridge.allowsDownloads)
            controller.removeObserver(token)
            // Asked once, and the rules stay for the other version.
            #expect(!ProxyController(defaults: defaults).closed)
            #expect(defaults.data(forKey: rules) == saved)
        }

        /// Quitting, damaged rules and rules that something else removed all lead back to the question.
        @Test func `The question returns until it is answered`() throws {
            let defaults = try #require(UserDefaults(suiteName: suite))
            try clean(defaults)
            defer { #expect(throws: Never.self) { try clean(defaults) } }
            defaults.set("damaged", forKey: rules)
            #expect(ProxyController(defaults: defaults).closed)
            #expect(ProxyController(defaults: defaults).closed)
            try DecisionReceipt.record(Data([1]), key: rules)
            defaults.removeObject(forKey: rules)
            #expect(ProxyController(defaults: defaults).closed)
            // Another program can’t answer for the person, with a plain value or a changed one.
            defaults.set(true, forKey: "store.direct")
            let asked = ProxyController(defaults: defaults)
            #expect(asked.closed)
            asked.browseDirectly()
            defaults.set(Data([9]), forKey: "protected.store.direct")
            #expect(ProxyController(defaults: defaults).closed)
        }
    }
#endif
