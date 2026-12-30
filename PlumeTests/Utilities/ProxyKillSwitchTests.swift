import AppKit
import Foundation
import Network
import Synchronization
import Testing
import WebKit
import XPC

@testable import Plume

/// End-to-end sandboxed kill-switch tests proving zero failover when a forced proxy is off, unreachable, or locked out.
@Suite(.serialized)
struct ProxyKillSwitchTests {
    @Test(.timeLimit(.minutes(1))) @MainActor
    func protectedPagesDenyPeers() async throws {
        let endpoint = ProxyEndpoint(name: "Offline", scheme: .http, host: "127.0.0.1", port: 9)
        var config = ProxyConfigurationSet()
        config.endpoints = [endpoint]
        config.globalRules = [try #require(ProxyRule(rawPattern: "protected.invalid", action: .proxy(endpoint.id)))]
        let controller = ProxyController(initial: config)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil)
        let view = try #require(storage.makeView(configuration: WKWebViewConfiguration()))
        let available = try await view.evaluateJavaScript(
            "typeof RTCPeerConnection === 'function' || typeof webkitRTCPeerConnection === 'function'",
            in: nil, contentWorld: .page)
        #expect(available as? Bool == false)
        let address = try #require(AddressInput.destination("https://plume-call.invalid/offer"))
        let page = ChromiumPage(
            storage: storage, space: nil,
            restoration: PageRestoration(address: address, engine: .chromium))
        let scripts = ScriptPolicy.preview(available: true, failure: nil)
        page.status.scripts = scripts
        let frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let surface = page.open { _ in }
        defer { page.close(); window.contentView = nil }
        surface.frame = frame
        window.contentView = surface
        surface.layoutSubtreeIfNeeded()
        for _ in 0..<300 where page.status.decoration.title != "Peers disabled" && page.status.failure == nil {
            try await Task.sleep(for: .milliseconds(40))
        }
        #expect(page.status.decoration.title == "Peers disabled")
        #expect(!page.status.showsDeviceAccess)
    }

    @Test(.timeLimit(.minutes(1))) @MainActor
    func isolatedHTTPHonorsPanicSwitch() async throws {
        var configuration = ProxyConfigurationSet()
        configuration.manualKillSwitch = true
        let controller = ProxyController(initial: configuration)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: UUID())
        let offer = try #require(AddressInput.destination("http://blocked-by-panic.local/")?.upgrade)
        let address = try #require(WebAddress(offer.plain))
        let page = WebKitPage(
            storage: storage, restoration: PageRestoration(address: address, httpVisit: offer, engine: .webKit))
        defer { page.close() }
        let loaded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            _ = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
        }
        #expect(!loaded)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.manualKillSwitch))
        #expect(page.status.httpOffer == nil)
    }

    @Test
    func `URLSession fails closed immediately when forced proxy on discard port is unreachable`() async throws {
        // RFC 863 port 9 has no listener on macOS and immediately refuses TCP locally.
        let deadEndpoint = ProxyEndpoint(name: "Offline Proxy", scheme: .http, host: "127.0.0.1", port: 9)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [deadEndpoint]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "killswitch-offline.invalid", action: .proxy(deadEndpoint.id)))
        ]

        let engine = ProxyRuleEngine(configuration: cfg)
        let configs = ProxyNetworkConfig.configurations(engine: engine, spaceID: nil)
        #expect(configs.count == 1)
        #expect(try #require(configs.first).allowFailover == false)

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 3
        sessionConfig.proxyConfigurations = configs
        let session = URLSession(configuration: sessionConfig)
        defer { session.invalidateAndCancel() }

        let target = try #require(URL(string: "https://app.killswitch-offline.invalid/secret"))
        // A request on the direct way looks up the name, which never exists. Only a refused proxy gives the other answer.
        let direct = URLSession(configuration: .ephemeral)
        defer { direct.invalidateAndCancel() }
        let lookup = await #expect(throws: URLError.self) { try await direct.data(from: target) }
        #expect(lookup?.code != .cannotConnectToHost)
        let error = await #expect(throws: URLError.self) { try await session.data(from: target) }
        #expect(error?.code == .cannotConnectToHost)
    }

    @Test @MainActor
    func `WebKit page blocks before network start when required proxy is unreachable`() async throws {
        let deadEndpoint = ProxyEndpoint(name: "Offline Proxy", scheme: .http, host: "127.0.0.1", port: 9)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [deadEndpoint]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "offline-proxy.invalid", action: .proxy(deadEndpoint.id)))
        ]

        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil)

        let targetURL = try #require(URL(string: "https://offline-proxy.invalid/dashboard"))
        let address = try #require(WebAddress(targetURL))
        let page = WebKitPage(
            storage: storage,
            restoration: PageRestoration(address: address),
            starter: StarterRules()
        )
        defer { page.close() }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            _ = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.proxyUnreachable("127.0.0.1:9")))
        #expect(page.status.retryAddress == address)
        #expect(page.status.recoveryEndpoint == deadEndpoint.id)
        #expect(controller.probeStates[deadEndpoint.id] == .unreachable)
        #expect(page.status.httpOffer == nil)
    }

    @Test @MainActor
    func `WebKit transport layer still fails closed with proxyBlocked if proxy drops mid-flight`() async throws {
        let deadEndpoint = ProxyEndpoint(name: "Midflight Drop", scheme: .http, host: "127.0.0.1", port: 9)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [deadEndpoint]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "midflight-drop.invalid", action: .proxy(deadEndpoint.id)))
        ]

        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        // Simulate pre-flight passing just before the proxy dies so WKWebsiteDataStore.proxyConfigurations
        // (`allowFailover = false`) must enforce the kill switch at the transport layer.
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil) { _ in true }

        let targetURL = try #require(URL(string: "https://midflight-drop.invalid/dashboard"))
        let address = try #require(WebAddress(targetURL))
        let page = WebKitPage(
            storage: storage,
            restoration: PageRestoration(address: address),
            starter: StarterRules()
        )
        defer { page.close() }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            _ = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.httpOffer == nil)
    }

    @Test @MainActor
    func `Manual kill switch cancels WebKit navigation immediately with proxyBlocked`() async throws {
        var cfg = ProxyConfigurationSet()
        cfg.manualKillSwitch = true
        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil)

        let panicURL = try #require(URL(string: "https://blocked-by-panic.invalid/"))
        let address = try #require(WebAddress(panicURL))
        let page = WebKitPage(
            storage: storage,
            restoration: PageRestoration(address: address),
            starter: StarterRules()
        )
        defer { page.close() }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            _ = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.manualKillSwitch))
    }

    @Test @MainActor
    func `Corrupted or tampered proxy storage engages automatic fail-closed lockout`() async throws {
        let failingStore = FakeFailingProxyStore()
        let controller = ProxyController(store: failingStore)
        #expect(controller.decision(forAuthority: "example.com", spaceID: nil) == .blocked(.storageUnavailable))
        await controller.load()

        #expect(controller.ready == true)
        #expect(controller.lockedOut == true)
        #expect(controller.decision(forAuthority: "example.com", spaceID: nil) == .blocked(.storageUnavailable))

        let configs = controller.networkConfigurations(for: nil)
        #expect(configs.count == 1)
        let everything = try #require(configs.first)
        #expect(everything.allowFailover == false)
        #expect(everything.matchDomains.isEmpty)
        #expect(ProxyNetworkConfig.excludedDomains(of: everything).isEmpty)

        // Explicit owner reset recovers cleanly from lockout.
        let reset = await controller.resetAfterLockout()
        #expect(reset == true)
        #expect(controller.lockedOut == false)
        #expect(controller.decision(forAuthority: "example.com", spaceID: nil) == .direct)
    }

    @Test
    func `Encrypted ProxyStore protects policy with AES-256-GCM and rejects tampering or cross-purpose replay`()
        async throws
    {
        let storage = LocalStorage(temporary: true, keys: FakeStorageKeys())
        let server = ProxyEndpoint(name: "Secret Corp Gateway", scheme: .socks5, host: "198.51.100.77", port: 1080)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "secret-internal.example", action: .proxy(server.id))),
            try #require(ProxyRule(rawPattern: ".internal", action: .proxy(server.id))),
        ]

        // A temporary store keeps its rules, receipt and committed copy under a name of its own.
        let savedKey = storage.proxyRecord
        #expect(savedKey != LocalStorage.proxyKey)
        defer { #expect(throws: Never.self) { try DurableRecord.remove(savedKey) } }

        try await storage.saveProxyConfiguration(cfg)
        let rawCiphertext = try #require(UserDefaults.standard.data(forKey: savedKey))
        // Plaintext domain, proxy name, and IP must NEVER appear in the stored preference bytes.
        let rawText = String(decoding: rawCiphertext, as: UTF8.self)
        #expect(!rawText.contains("secret-internal.example"))
        #expect(!rawText.contains("Secret Corp Gateway"))
        #expect(!rawText.contains("198.51.100.77"))

        // Authenticated round-trip succeeds.
        let loaded = try await storage.proxyConfiguration()
        #expect(loaded == cfg)

        // Without a committed copy to go back to, tampering a single byte must fail decryption (fail closed).
        try FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "Committed/" + savedKey))
        var tampered = rawCiphertext
        tampered[tampered.count - 1] ^= 0xFF
        UserDefaults.standard.set(tampered, forKey: savedKey)
        await #expect(throws: (any Error).self) {
            _ = try await storage.proxyConfiguration()
        }

        // Cross-purpose replay (sealing valid JSON under another purpose such as external.routes.v1) must fail.
        let plaintext = try JSONEncoder().encode(cfg)
        let wrongPurpose = try await storage.cipher().seal(plaintext, for: "external.routes.v1")
        UserDefaults.standard.set(wrongPurpose, forKey: savedKey)
        await #expect(throws: (any Error).self) {
            _ = try await storage.proxyConfiguration()
        }
    }

    @Test
    func `Deleted or older proxy rules lock browsing instead of opening a direct route`() async throws {
        let storage = LocalStorage(temporary: true, keys: FakeStorageKeys())
        let key = storage.proxyRecord
        defer { #expect(throws: Never.self) { try DurableRecord.remove(key) } }
        var rules = ProxyConfigurationSet()
        rules.globalRules = [try #require(ProxyRule(rawPattern: "old.example", action: .block))]
        try await storage.saveProxyConfiguration(rules)
        let old = try #require(UserDefaults.standard.data(forKey: key))
        rules.globalRules = [try #require(ProxyRule(rawPattern: "new.example", action: .block))]
        try await storage.saveProxyConfiguration(rules)
        let current = try #require(UserDefaults.standard.data(forKey: key))
        #expect(try await storage.proxyConfiguration() == rules)

        // The old copy is authentic, but no longer the last one. The committed rules replace it.
        for stored in [old, Data([1]), nil] {
            UserDefaults.standard.set(stored, forKey: key)
            #expect(try await storage.proxyConfiguration() == rules)
            #expect(UserDefaults.standard.data(forKey: key) == current)
        }

        // Without the committed copy too, nothing proves which rules are the last ones.
        try FileManager.default.removeItem(at: URL.applicationSupportDirectory.appending(path: "Committed/" + key))
        for stored in [old, nil] {
            UserDefaults.standard.set(stored, forKey: key)
            await #expect(throws: LocalStorage.Failure.invalid) { try await storage.proxyConfiguration() }
        }

        // An earlier version quit between the receipt and the file, so either copy may be the one on disk.
        DecisionReceipt.interrupt(current, replacing: old, key: key)
        for copy in [old, current] {
            UserDefaults.standard.set(copy, forKey: key)
            #expect(try await storage.proxyConfiguration() != nil)
        }
        UserDefaults.standard.removeObject(forKey: key)
        await #expect(throws: LocalStorage.Failure.invalid) { try await storage.proxyConfiguration() }
    }

    @Test
    func `GoogleSuggestions obeys proxy kill switch and attaches fail-closed proxy configurations`() throws {
        let server = ProxyEndpoint(name: "Corp Proxy", host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "google.com", action: .proxy(server.id)))
        ]
        let engine = ProxyRuleEngine(configuration: cfg)
        let sessionConfig = try #require(GoogleSuggestions.configuration(proxyEngine: engine, spaceID: nil))
        #expect(sessionConfig.proxyConfigurations.count == 1)
        #expect(sessionConfig.proxyConfigurations[0].allowFailover == false)

        // Lockout or manual kill switch must prevent creating any session configuration.
        let lockedConfig = GoogleSuggestions.configuration(
            proxyEngine: ProxyRuleEngine(configuration: cfg, lockedOut: true), spaceID: nil
        )
        #expect(lockedConfig == nil)

        var panicCfg = cfg
        panicCfg.manualKillSwitch = true
        let panicConfig = GoogleSuggestions.configuration(
            proxyEngine: ProxyRuleEngine(configuration: panicCfg), spaceID: nil
        )
        #expect(panicConfig == nil)
    }

    @Test @MainActor
    func `Dynamic host promotion promotes token-matched hosts into store proxyConfigurations before navigation`()
        async throws
    {
        let server = ProxyEndpoint(name: "Corp Proxy", host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: ".internal", action: .proxy(server.id)))
        ]
        let controller = ProxyController(initial: cfg)
        let bridge = WebKitProxyBridge(controller: controller, spaceID: nil) { _ in true }
        let store = WKWebsiteDataStore.nonPersistent()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        let webView = WKWebView(frame: .zero, configuration: config)

        let url = try #require(URL(string: "https://api.internal.example/v1"))
        let prep = await bridge.prepareNavigation(to: url, store: store, view: webView)

        #expect(prep == .allow(.proxy(server, source: .globalRule(".internal"))))
        #expect(store.proxyConfigurations.count == 1)
        #expect(store.proxyConfigurations[0].allowFailover == false)
        #expect(store.proxyConfigurations[0].matchDomains.contains("api.internal.example"))
    }

    @Test @MainActor func `A new host or rule replaces the list that is kept for the next page`() async throws {
        let server = ProxyEndpoint(name: "Corp Proxy", host: "198.51.100.10", port: 9090)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [server]
        cfg.globalRules = [try #require(ProxyRule(rawPattern: ".internal", action: .proxy(server.id)))]
        let controller = ProxyController(initial: cfg)
        let bridge = WebKitProxyBridge(controller: controller, spaceID: nil) { _ in true }
        let first = bridge.currentBlockList()
        #expect(bridge.currentBlockList() == first && first.json != nil)
        let url = try #require(URL(string: "https://api.internal.example/v1"))
        #expect(bridge.openRoute(to: url, controller.decision(for: url, spaceID: nil)))
        let promoted = bridge.currentBlockList()
        #expect(promoted.digest != first.digest && promoted.json?.contains("api") == true)
        _ = await controller.addRules(from: "*-build.example", action: .block, scope: .global)
        let changed = bridge.currentBlockList()
        #expect(changed.digest != promoted.digest && changed.json?.contains("build") == true)
    }

    @Test @MainActor
    func retryRequiresSamePolicyAndForegroundGET() async throws {
        let server = ProxyEndpoint(name: "Test", host: "127.0.0.1", port: 9090)
        var config = ProxyConfigurationSet()
        config.endpoints = [server]
        config.globalRules = [try #require(ProxyRule(rawPattern: "coast.example", action: .proxy(server.id)))]
        let controller = ProxyController(initial: config)
        controller.fixtureProbe = { _ in .reachable(milliseconds: 3) }
        let page = PageNavigation()
        page.proxyController = controller
        page.failure = .proxyBlocked
        page.proxyDecision = .blocked(.proxyUnreachable(server.displayAddress))
        let url = try #require(URL(string: "https://coast.example/birds"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        #expect(TransferPolicy.address(request) == nil)
        request.httpMethod = "GET"
        request.httpBody = Data([1])
        #expect(TransferPolicy.address(request) == nil)
        page.retryAddress = TransferPolicy.address(URLRequest(url: url))
        page.armProxyRecovery()
        #expect(!page.takeProxyRetry())
        await controller.probeEndpoint(server.id)
        page.passive = true
        #expect(!page.takeProxyRetry())
        page.passive = false
        #expect(page.takeProxyRetry())
        #expect(!page.takeProxyRetry())
        page.armProxyRecovery()
        await controller.setManualKillSwitch(true)
        #expect(page.recoveryEndpoint == nil)
        await controller.setManualKillSwitch(false)
        await controller.probeEndpoint(server.id)
        #expect(!page.takeProxyRetry())
        controller.fixtureProbe = { _ in
            await controller.setManualKillSwitch(true)
            return .reachable(milliseconds: 1)
        }
        let bridge = WebKitProxyBridge(controller: controller, spaceID: nil)
        let stale = await bridge.checkedDecision(for: url)
        controller.fixtureProbe = nil
        #expect(stale == .blocked(.manualKillSwitch))
        #expect(controller.probeStates[server.id] == nil)
    }

    @Test @MainActor
    func proxyRecoversAcrossViews() async throws {
        let proxy = ProxyEndpoint(name: "Test", host: "127.0.0.1", port: 9090)
        var config = ProxyConfigurationSet()
        config.endpoints = [proxy]
        config.globalRules = [try #require(ProxyRule(rawPattern: "coast.example", action: .proxy(proxy.id)))]
        let controller = ProxyController(initial: config)
        let bridge = WebKitProxyBridge(controller: controller, spaceID: nil) { _ in false }
        let store = WKWebsiteDataStore.nonPersistent()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let first = WKWebView(frame: .zero, configuration: configuration)
        let second = WKWebView(frame: .zero, configuration: configuration)
        let url = try #require(URL(string: "https://coast.example/tide"))
        #expect(bridge.classifyFailure(for: url, error: URLError(.notConnectedToInternet)) == nil)
        #expect(bridge.classifyFailure(for: url, error: URLError(.serverCertificateUntrusted)) == nil)
        #expect(bridge.classifyFailure(for: url, error: URLError(.cannotConnectToHost)) == .proxyBlocked)
        let initial = await bridge.prepareNavigation(to: url, store: store, view: first)
        #expect(initial == .block(.blocked(.proxyUnreachable(proxy.displayAddress))))
        bridge.checkProxyReachability = { _ in true }
        for page in [first, second] {
            let prepared = await bridge.prepareNavigation(to: url, store: store, view: page)
            #expect(prepared == .allow(.proxy(proxy, source: .globalRule("coast.example"))))
            #expect(store.proxyConfigurations.first?.allowFailover == false)
        }
        await controller.setManualKillSwitch(true)
        let blocked = await bridge.prepareNavigation(to: url, store: store, view: second)
        #expect(blocked == .block(.blocked(.manualKillSwitch)))
    }

    @Test @MainActor
    func `Space rules isolate between spaces while global rules protect private windows`() async throws {
        let spaceWork = UUID()
        let spacePersonal = UUID()
        let corpProxy = ProxyEndpoint(name: "Corp", host: "198.51.100.10", port: 9090)
        let personalProxy = ProxyEndpoint(name: "Home", host: "198.51.100.20", port: 8080)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [corpProxy, personalProxy]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "global-secret.example", action: .proxy(corpProxy.id)))
        ]
        cfg.spaces[spaceWork] = SpaceProxyConfig(
            mode: .allTraffic, defaultEndpointID: corpProxy.id, rules: [], bypassLocalhost: true
        )
        cfg.spaces[spacePersonal] = SpaceProxyConfig(
            mode: .rules,
            defaultEndpointID: personalProxy.id,
            rules: [try #require(ProxyRule(rawPattern: "home-only.example", action: .proxy(personalProxy.id)))],
            bypassLocalhost: true
        )

        let controller = ProxyController(initial: cfg)
        // Space Work proxies everything through Corp.
        #expect(
            controller.decision(forAuthority: "news.example", spaceID: spaceWork)
                == .proxy(corpProxy, source: .spaceAllTraffic))
        // Space Personal goes direct for news.example and proxies home-only.example through Home.
        #expect(controller.decision(forAuthority: "news.example", spaceID: spacePersonal) == .direct)
        #expect(
            controller.decision(forAuthority: "home-only.example", spaceID: spacePersonal)
                == .proxy(personalProxy, source: .spaceRule("home-only.example"))
        )
        // Private window (spaceID == nil) enforces global rules and never inherits Personal's space rules.
        #expect(
            controller.decision(forAuthority: "global-secret.example", spaceID: nil)
                == .proxy(corpProxy, source: .globalRule("global-secret.example"))
        )
        #expect(controller.decision(forAuthority: "home-only.example", spaceID: nil) == .direct)

        // One-click per-site override in Personal space takes immediate effect and clears cleanly.
        let saved = await controller.setSiteOverride(
            authority: "override.example:8443", action: .proxy(corpProxy.id), in: spacePersonal
        )
        #expect(saved == true)
        #expect(
            controller.decision(forAuthority: "override.example:8443", spaceID: spacePersonal)
                == .proxy(corpProxy, source: .spaceRule("override.example"))
        )
        let cleared = await controller.setSiteOverride(
            authority: "override.example:8443", action: nil, in: spacePersonal)
        #expect(cleared == true)
        #expect(controller.decision(forAuthority: "override.example:8443", spaceID: spacePersonal) == .direct)
    }

    @Test @MainActor
    func `Chromium page blocks before network start when required proxy is unreachable`() async throws {
        try #require(ChromiumEngine.installed)
        let deadEndpoint = ProxyEndpoint(name: "Offline Proxy", scheme: .http, host: "127.0.0.1", port: 9)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [deadEndpoint]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "chromium-offline-proxy.invalid", action: .proxy(deadEndpoint.id)))
        ]

        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil)

        let targetURL = try #require(URL(string: "https://chromium-offline-proxy.invalid/dashboard"))
        let address = try #require(WebAddress(targetURL))
        let page = ChromiumPage(
            storage: storage, space: nil, restoration: PageRestoration(address: address, engine: .chromium)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        defer {
            page.close()
            window.contentView = nil
        }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            let view = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
            view.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.proxyUnreachable("127.0.0.1:9")))
        #expect(page.status.retryAddress == address)
        #expect(page.status.recoveryEndpoint == deadEndpoint.id)
        #expect(controller.probeStates[deadEndpoint.id] == .unreachable)
        #expect(page.status.httpOffer == nil)
    }

    @Test @MainActor
    func `Chromium mandatory PAC fails closed inside PlumeEngine when proxy drops mid-flight`() async throws {
        try #require(ChromiumEngine.installed)
        let deadEndpoint = ProxyEndpoint(name: "Midflight Drop", scheme: .http, host: "127.0.0.1", port: 9)
        var cfg = ProxyConfigurationSet()
        cfg.endpoints = [deadEndpoint]
        cfg.globalRules = [
            try #require(ProxyRule(rawPattern: "chromium-midflight.invalid", action: .proxy(deadEndpoint.id)))
        ]

        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        // Bypass Swift pre-flight so the request crosses XPC into real PlumeEngine + Chromium 156,
        // proving Chromium's mandatory PAC (`pac_mandatory: true`) fails closed with zero fallback.
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil) { _ in true }

        let targetURL = try #require(URL(string: "https://chromium-midflight.invalid/secret"))
        let address = try #require(WebAddress(targetURL))
        let page = ChromiumPage(
            storage: storage, space: nil, restoration: PageRestoration(address: address, engine: .chromium)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        defer {
            page.close()
            window.contentView = nil
        }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            let view = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
            view.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.proxyUnreachable("127.0.0.1:9")))
        #expect(page.status.httpOffer == nil)
    }

    @Test @MainActor
    func `Chromium IO-thread ProxyGuard cancels network loads directly when lockout is enforced`() async throws {
        try #require(ChromiumEngine.installed)
        let pageID = UUID().uuidString
        let sessionID = UUID().uuidString
        let receiver = FakeChromiumProxyReceiver()
        guard ChromiumEngine.shared.attach(receiver, page: pageID) else {
            Issue.record("Failed to attach to PlumeEngine for ProxyGuard verification.")
            return
        }
        defer { ChromiumEngine.shared.detach(page: pageID) }
        await ChromiumEngine.shared.waitForRestart(page: pageID)

        let lockoutConfig = ChromiumProxyConfig.build(
            engine: ProxyRuleEngine(configuration: .empty, lockedOut: true), spaceID: nil
        )
        #expect(lockoutConfig.blockMode == 2)
        ChromiumEngine.shared.send(
            ChromiumPolicy(rules: lockoutConfig, config: lockoutConfig),
            to: ChromiumContext(space: sessionID, memory: true))
        ChromiumEngine.shared.send(ChromiumMessage.create, page: pageID) {
            $0["space"] = sessionID
            $0["private"] = true
            $0["url"] = "about:blank"
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
            $0["visible"] = true
        }
        ChromiumEngine.shared.send(ChromiumMessage.navigate, page: pageID) {
            $0["url"] = "https://lockout-io-proof.invalid/"
            $0["http"] = false
        }

        let outcome = await receiver.waitForBlock(timeout: .seconds(10))
        #expect(outcome == "proxy")
        // The proxy looks up names itself, so Chromium must not ask another resolver while rules apply to an open page.
        #expect(await ChromiumEngine.shared.confirmSecureDNS(false))
        #expect(await !ChromiumEngine.shared.confirmSecureDNS(true))
        ChromiumEngine.shared.useSecureDNS(false)
    }

    @Test(arguments: [
        (["block\n\n/admin"], "/x/%41DMIN"), (["needsRoute\n\n/api"], "/api"), (["block\npaths.invalid"], "/"),
        (["allow\n\n/x"], "/"), (["routed\n\n"], "/"), (["block\n\n" + String(repeating: "x", count: 1024)], "/"),
    ]) @MainActor
    func `Chromium cancels blocked paths and refuses malformed path rules`(paths: [String], path: String) async throws {
        try #require(ChromiumEngine.installed)
        let (page, space) = (UUID().uuidString, UUID().uuidString)
        let receiver = FakeChromiumProxyReceiver()
        try #require(ChromiumEngine.shared.attach(receiver, page: page))
        defer { ChromiumEngine.shared.detach(page: page) }
        await ChromiumEngine.shared.waitForRestart(page: page)
        ChromiumEngine.shared.send(ChromiumMessage.proxy) { message in
            message["space"] = space
            message["private"] = true
            message["mode"] = "pac_script"
            message["pacUrl"] = Self.closedScript
            message["pacMandatory"] = true
            message["webrtcPolicy"] = "disable_non_proxied_udp"
            message["dohMode"] = "off"
            message["builtInDns"] = false
            message["blockMode"] = Int64(0)
            let list = xpc_array_create_empty()
            for line in paths { unsafe xpc_array_set_string(list, XPC_ARRAY_APPEND, line) }
            message["paths"] = XPCArray(list)
        }
        ChromiumEngine.shared.send(ChromiumMessage.create, page: page) {
            $0["space"] = space
            $0["private"] = true
            $0["url"] = "about:blank"
            $0["width"] = Int64(640)
            $0["height"] = Int64(480)
            $0["scale"] = 1.0
            $0["visible"] = true
        }
        ChromiumEngine.shared.send(ChromiumMessage.navigate, page: page) {
            $0["url"] = "https://paths.invalid" + path
            $0["http"] = false
        }
        #expect(await receiver.waitForBlock(timeout: .seconds(10)) == "proxy")
    }

    /// Sends every request to a closed port, so a rule that fails to block still reaches no network.
    private static let closedScript =
        "data:application/x-ns-proxy-autoconfig;base64,"
        + Data(#"function FindProxyForURL(url, host) { return "PROXY 127.0.0.1:9"; }"#.utf8).base64EncodedString()

    @Test @MainActor
    func `Manual kill switch cancels Chromium navigation immediately with proxyBlocked`() async throws {
        try #require(ChromiumEngine.installed)
        var cfg = ProxyConfigurationSet()
        cfg.manualKillSwitch = true
        let controller = ProxyController(initial: cfg)
        let storage = WebKitStorage()
        storage.proxy = WebKitProxyBridge(controller: controller, spaceID: nil)

        let panicURL = try #require(URL(string: "https://chromium-panic-block.invalid/"))
        let address = try #require(WebAddress(panicURL))
        let page = ChromiumPage(
            storage: storage, space: nil, restoration: PageRestoration(address: address, engine: .chromium)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        defer {
            page.close()
            window.contentView = nil
        }

        let succeeded = await withCheckedContinuation { continuation in
            let resumed = Atomic<Bool>(false)
            let view = page.open { ok in
                if resumed.compareExchange(expected: false, desired: true, ordering: .acquiringAndReleasing).exchanged {
                    continuation.resume(returning: ok)
                }
            }
            view.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }

        #expect(succeeded == false)
        #expect(page.status.failure == .proxyBlocked)
        #expect(page.status.proxyDecision == .blocked(.manualKillSwitch))
        #expect(page.status.httpOffer == nil)
    }
}

/// Minimal receiver observing raw engine `blocked` events to verify PlumeEngine's IO-thread ProxyGuard directly.
private final class FakeChromiumProxyReceiver: ChromiumReceiver {
    private var blockedReason: String?
    private var continuation: CheckedContinuation<String?, Never>?
    private var timeoutTask: Task<Void, Never>?

    func receive(_ operation: String, _ message: ChromiumEvent) {
        if operation == ChromiumMessage.blocked, let reason = message.string("reason", limit: 32) {
            finish(with: reason)
        }
    }

    func engineEnded() {
        finish(with: nil)
    }

    private func finish(with reason: String?) {
        blockedReason = reason
        timeoutTask?.cancel()
        timeoutTask = nil
        continuation?.resume(returning: reason)
        continuation = nil
    }

    func waitForBlock(timeout: Duration) async -> String? {
        if let blockedReason { return blockedReason }
        return await withCheckedContinuation { cont in
            self.continuation = cont
            self.timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(with: nil)
            }
        }
    }
}

/// Test double whose read always throws to verify automatic fail-closed lockout.
private nonisolated struct FakeFailingProxyStore: ProxyStore {
    func load() async throws -> ProxyConfigurationSet? {
        throw LocalStorage.Failure.invalid
    }

    func save(_ configuration: ProxyConfigurationSet) async throws {}
}
