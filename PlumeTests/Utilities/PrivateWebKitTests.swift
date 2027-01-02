import AppKit
import Foundation
import Synchronization
import Testing
import WebKit

@testable import Plume

/// Verifies Plume's private WebKit switch bridge for present, missing, mismatched, and live-page behavior.
struct PrivateWebKitTests {
    @Test func `Concurrent launch requests share one capability lookup`() async {
        let calls = ProbeCalls()
        let expected = PrivateWebKit.Capabilities(
            adaptiveDarkMode: true, forceDisableAdaptiveDarkMode: true,
            predominantPageAppearance: true, fingerprintingProtection: false)
        let probe = PrivateWebKit.LaunchProbe {
            calls.count.add(1, ordering: .relaxed)
            return expected
        }
        async let firstRequest = probe.capabilities()
        async let secondRequest = probe.capabilities()
        let (first, second) = await (firstRequest, secondRequest)

        #expect(first == expected)
        #expect(first == second)
        #expect(await probe.capabilities() == expected)
        #expect(calls.count.load(ordering: .relaxed) == 1)
    }

    @Test func `Missing selectors report every switch unavailable without crashing`() async {
        let missing = PrivateWebKit(
            selectors: .init(
                setAdaptiveDarkMode: "_plumeMissingSetAdaptiveDarkMode:",
                getAdaptiveDarkMode: "_plumeMissingGetAdaptiveDarkMode",
                setForceDisableAdaptiveDarkMode: "_plumeMissingSetForceDisable:",
                getForceDisableAdaptiveDarkMode: "_plumeMissingGetForceDisable",
                setDetectsPredominantPageAppearance: "_plumeMissingSetDetectsAppearance:",
                getDetectsPredominantPageAppearance: "_plumeMissingGetDetectsAppearance",
                getPredominantPageAppearance: "_plumeMissingGetAppearance",
                setNetworkConnectionIntegrityPolicy: "_plumeMissingSetIntegrity:",
                getNetworkConnectionIntegrityPolicy: "_plumeMissingGetIntegrity"
            ))

        let capabilities = await missing.probeCapabilities()
        #expect(!capabilities.adaptiveDarkMode)
        #expect(!capabilities.forceDisableAdaptiveDarkMode)
        #expect(!capabilities.predominantPageAppearance)
        #expect(!capabilities.fingerprintingProtection)
        #expect(!capabilities.isAllAvailable)

        await MainActor.run {
            let preferences = ResolverPreferences()
            let webpagePreferences = WKWebpagePreferences()
            let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())

            #expect(
                missing.setAdaptiveDarkModeEnabled(true, on: preferences)
                    == .unavailable(selector: "_plumeMissingSetAdaptiveDarkMode:"))
            #expect(missing.isAdaptiveDarkModeEnabled(on: preferences) == nil)

            #expect(
                missing.setForceDisableAdaptiveDarkMode(true, on: webpagePreferences)
                    == .unavailable(selector: "_plumeMissingSetForceDisable:"))
            #expect(missing.isAdaptiveDarkModeForceDisabled(on: webpagePreferences) == nil)

            #expect(
                missing.setDetectsPredominantPageAppearance(true, on: preferences)
                    == .unavailable(selector: "_plumeMissingSetDetectsAppearance:"))
            #expect(missing.detectsPredominantPageAppearance(on: preferences) == nil)
            #expect(missing.predominantPageAppearance(of: webView) == nil)

            #expect(
                missing.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: webpagePreferences)
                    == .unavailable(selector: "_plumeMissingSetIntegrity:"))
            #expect(missing.networkConnectionIntegrityPolicy(on: webpagePreferences) == nil)
        }
    }

    @Test func `Mismatched Objective-C signatures are rejected safely instead of invoking an invalid IMP`() async {
        // `description` returns an NSString (`@`), not BOOL/NSInteger/NSUInteger; `isEqual:` takes an object (`@`), not BOOL/NSUInteger.
        let mismatched = PrivateWebKit(
            selectors: .init(
                setAdaptiveDarkMode: "isEqual:",
                getAdaptiveDarkMode: "description",
                setForceDisableAdaptiveDarkMode: "isEqual:",
                getForceDisableAdaptiveDarkMode: "description",
                setDetectsPredominantPageAppearance: "isEqual:",
                getDetectsPredominantPageAppearance: "description",
                getPredominantPageAppearance: "description",
                setNetworkConnectionIntegrityPolicy: "isEqual:",
                getNetworkConnectionIntegrityPolicy: "description"
            ))

        let capabilities = await mismatched.probeCapabilities()
        #expect(!capabilities.adaptiveDarkMode)
        #expect(!capabilities.forceDisableAdaptiveDarkMode)
        #expect(!capabilities.predominantPageAppearance)
        #expect(!capabilities.fingerprintingProtection)

        await MainActor.run {
            let preferences = WKPreferences()
            let webpagePreferences = WKWebpagePreferences()
            let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())

            #expect(mismatched.setAdaptiveDarkModeEnabled(true, on: preferences) == .unavailable(selector: "isEqual:"))
            #expect(mismatched.isAdaptiveDarkModeEnabled(on: preferences) == nil)
            #expect(
                mismatched.setForceDisableAdaptiveDarkMode(true, on: webpagePreferences)
                    == .unavailable(selector: "isEqual:"))
            #expect(mismatched.isAdaptiveDarkModeForceDisabled(on: webpagePreferences) == nil)
            #expect(
                mismatched.setDetectsPredominantPageAppearance(true, on: preferences)
                    == .unavailable(selector: "isEqual:"))
            #expect(mismatched.detectsPredominantPageAppearance(on: preferences) == nil)
            #expect(mismatched.predominantPageAppearance(of: webView) == nil)
            #expect(
                mismatched.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: webpagePreferences)
                    == .unavailable(selector: "isEqual:"))
            #expect(mismatched.networkConnectionIntegrityPolicy(on: webpagePreferences) == nil)
        }
    }

    @Test @MainActor func `The live switches toggle where supported and report older-system fallback`() async {
        let bridge = PrivateWebKit.live
        let preferences = WKPreferences()
        let webpagePreferences = WKWebpagePreferences()
        let capabilities = await bridge.probeCapabilities()

        if #available(macOS 27.3, *) {
            #expect(capabilities.isAllAvailable)
            #expect(bridge.setAdaptiveDarkModeEnabled(true, on: preferences) == .applied)
            #expect(bridge.isAdaptiveDarkModeEnabled(on: preferences) == true)
            #expect(bridge.setAdaptiveDarkModeEnabled(false, on: preferences) == .applied)
            #expect(bridge.isAdaptiveDarkModeEnabled(on: preferences) == false)

            #expect(bridge.setForceDisableAdaptiveDarkMode(true, on: webpagePreferences) == .applied)
            #expect(bridge.isAdaptiveDarkModeForceDisabled(on: webpagePreferences) == true)
            #expect(bridge.setForceDisableAdaptiveDarkMode(false, on: webpagePreferences) == .applied)
            #expect(bridge.isAdaptiveDarkModeForceDisabled(on: webpagePreferences) == false)

            #expect(bridge.setDetectsPredominantPageAppearance(true, on: preferences) == .applied)
            #expect(bridge.detectsPredominantPageAppearance(on: preferences) == true)
            #expect(bridge.setDetectsPredominantPageAppearance(false, on: preferences) == .applied)
            #expect(bridge.detectsPredominantPageAppearance(on: preferences) == false)
        } else {
            #expect(!capabilities.adaptiveDarkMode)
            #expect(
                bridge.setAdaptiveDarkModeEnabled(true, on: preferences)
                    == .unavailable(selector: bridge.selectors.setAdaptiveDarkMode))
            #expect(bridge.isAdaptiveDarkModeEnabled(on: preferences) == nil)
        }

        #expect(capabilities.fingerprintingProtection)
        #expect(bridge.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: webpagePreferences) == .applied)
        #expect(bridge.networkConnectionIntegrityPolicy(on: webpagePreferences) == .plumeDefault)
        #expect(bridge.setNetworkConnectionIntegrityPolicy(.disabled, on: webpagePreferences) == .applied)
        #expect(bridge.networkConnectionIntegrityPolicy(on: webpagePreferences) == .disabled)
    }

    @Test(arguments: ["_plumeMissingGetter", "description"])
    @MainActor func `A missing or mismatched getter prevents the preference from changing`(getter: String) {
        let preferences = TestPreferences()
        let webpagePreferences = WKWebpagePreferences()
        let setter = NSStringFromSelector(#selector(setter: TestPreferences.testAdaptiveDarkMode))
        let workingGetter = NSStringFromSelector(#selector(getter: TestPreferences.testAdaptiveDarkMode))
        let working = PrivateWebKit(selectors: .init(setAdaptiveDarkMode: setter, getAdaptiveDarkMode: workingGetter))
        let bridge = PrivateWebKit(
            selectors: .init(
                setAdaptiveDarkMode: setter, getAdaptiveDarkMode: getter, getNetworkConnectionIntegrityPolicy: getter))

        #expect(working.setAdaptiveDarkModeEnabled(true, on: preferences) == .applied)
        #expect(working.isAdaptiveDarkModeEnabled(on: preferences) == true)
        #expect(working.setAdaptiveDarkModeEnabled(false, on: preferences) == .applied)
        #expect(working.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: webpagePreferences) == .applied)

        #expect(bridge.setAdaptiveDarkModeEnabled(true, on: preferences) == .unavailable(selector: getter))
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(.disabled, on: webpagePreferences)
                == .unavailable(selector: getter))
        #expect(working.isAdaptiveDarkModeEnabled(on: preferences) == false)
        #expect(working.networkConnectionIntegrityPolicy(on: webpagePreferences) == .plumeDefault)
    }

    @Test @MainActor func `Turning privacy flags on and off keeps HTTPS only enabled`() throws {
        let bridge = PrivateWebKit.live
        let preferences = WKWebpagePreferences()
        let httpsOnly = PrivateWebKit.NetworkConnectionIntegrityPolicy(rawValue: 1 << 2)
        // Independent WebKit values for baseline, fingerprinting, network privacy and link filtering.
        #expect(PrivateWebKit.NetworkConnectionIntegrityPolicy.plumeDefault.rawValue == 449)
        try #require(bridge.setNetworkConnectionIntegrityPolicy(httpsOnly, on: preferences) == .applied)
        try #require(bridge.networkConnectionIntegrityPolicy(on: preferences) == httpsOnly)
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences)?.rawValue == 4)

        #expect(bridge.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: preferences) == .applied)
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences) == httpsOnly.union(.plumeDefault))
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences)?.rawValue == 453)
        #expect(bridge.setNetworkConnectionIntegrityPolicy(.disabled, on: preferences) == .applied)
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences) == httpsOnly)
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences)?.rawValue == 4)
    }

    @Test @MainActor func `A missing setter leaves enabled protection intact`() throws {
        let working = PrivateWebKit.live
        let preferences = WKWebpagePreferences()
        let setter = "_plumeMissingSetIntegrity:"
        let missing = PrivateWebKit(selectors: .init(setNetworkConnectionIntegrityPolicy: setter))
        try #require(working.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: preferences) == .applied)
        try #require(working.networkConnectionIntegrityPolicy(on: preferences) == .plumeDefault)

        #expect(
            missing.setNetworkConnectionIntegrityPolicy(.disabled, on: preferences) == .unavailable(selector: setter))
        #expect(working.networkConnectionIntegrityPolicy(on: preferences) == .plumeDefault)
    }

    @Test @MainActor func `A stripped privacy policy is reported and the previous protection is restored`() {
        let bridge = PrivateWebKit.live
        let preferences = WKWebpagePreferences()
        let unsupportedOnly = PrivateWebKit.NetworkConnectionIntegrityPolicy(rawValue: 1 << 30)

        #expect(bridge.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: preferences) == .applied)
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(unsupportedOnly, on: preferences)
                == .unavailable(selector: bridge.selectors.getNetworkConnectionIntegrityPolicy))
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences) == .plumeDefault)
    }

    @Test @MainActor func `A policy that cannot be restored makes the preferences unusable`() {
        let preferences = UnrestorablePreferences()
        let setter = NSStringFromSelector(#selector(UnrestorablePreferences.writePolicy(_:)))
        let getter = NSStringFromSelector(#selector(getter: UnrestorablePreferences.policy))
        let bridge = PrivateWebKit(
            selectors: .init(setNetworkConnectionIntegrityPolicy: setter, getNetworkConnectionIntegrityPolicy: getter))
        let original = PrivateWebKit.NetworkConnectionIntegrityPolicy.plumeDefault
        let requested = PrivateWebKit.NetworkConnectionIntegrityPolicy.baselineProtections

        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences) == original)
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(requested, on: preferences)
                == .restorationFailed(selector: setter))
        #expect(preferences.writes == [requested.rawValue, original.rawValue])
        #expect(bridge.networkConnectionIntegrityPolicy(on: preferences) == .disabled)
    }

    @Test @MainActor func `Byte and 32-bit integer accessors cannot be used for Bool and UInt`() {
        let preferences = TestPreferences()
        let webpagePreferences = NarrowWebpagePreferences()
        let byteSetter = NSStringFromSelector(#selector(setter: TestPreferences.byteValue))
        let byteGetter = NSStringFromSelector(#selector(getter: TestPreferences.byteValue))
        let integerSetter = NSStringFromSelector(#selector(setter: NarrowWebpagePreferences.integerValue))
        let integerGetter = NSStringFromSelector(#selector(getter: NarrowWebpagePreferences.integerValue))
        let bridge = PrivateWebKit(
            selectors: .init(
                setAdaptiveDarkMode: byteSetter, getAdaptiveDarkMode: byteGetter,
                setNetworkConnectionIntegrityPolicy: integerSetter, getNetworkConnectionIntegrityPolicy: integerGetter))

        #expect(bridge.setAdaptiveDarkModeEnabled(true, on: preferences) == .unavailable(selector: byteSetter))
        #expect(bridge.isAdaptiveDarkModeEnabled(on: preferences) == nil)
        #expect(preferences.byteValue == 0)
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: webpagePreferences)
                == .unavailable(selector: integerSetter))
        #expect(bridge.networkConnectionIntegrityPolicy(on: webpagePreferences) == nil)
        #expect(webpagePreferences.integerValue == 0)
    }

    @Test @MainActor func extraTrackingChoice() throws {
        let policy = ProtectionPolicy()
        let source = try #require(URL(string: "https://shop.example:443/login"))
        let secure = try #require(WebAddress(source))
        let standard = DocumentProtection()
        let relaxed = DocumentProtection(extraTracking: false)
        #expect(policy.document(secure, isolated: false) == standard)
        policy.set("shop.example", to: relaxed)
        #expect(policy.document(secure, isolated: false) == relaxed)
        #expect(policy.document(secure, isolated: true) == standard)
        #expect(ProtectionPolicy().document(secure, isolated: false) == standard)
        #expect(!policy.canResume("shop.example"))
        for destination in ["http://shop.example/", "https://shop.example:8443/", "https://a.shop.example/"] {
            let url = try #require(URL(string: destination))
            let address = try #require(WebAddress(url))
            let target = policy.document(address, isolated: false)
            #expect(target == standard)
            #expect(!relaxed.meets(target))
        }
        #expect(standard.meets(relaxed))
        let bridge = PrivateWebKit.live
        let prefs = WKWebpagePreferences()
        let original = try #require(bridge.networkConnectionIntegrityPolicy(on: prefs))
        try #require(relaxed.apply(to: prefs).isApplied)
        let applied = try #require(bridge.networkConnectionIntegrityPolicy(on: prefs))
        #expect(
            applied == original.union([.fingerprintingProtections, .enhancedNetworkPrivacy, .linkDecorationFiltering]))
        try #require(standard.apply(to: prefs).isApplied)
        try #require(relaxed.apply(to: prefs).isApplied)
        #expect(bridge.networkConnectionIntegrityPolicy(on: prefs) == original.union(.plumeDefault))
        policy.clear()
        #expect(policy.document(secure, isolated: false) == standard)
        #expect(!policy.canResume("shop.example"))
    }

    @Test @MainActor func `Ordinary tracking opt-in follows the shared default with independent site choices`() throws {
        let preference = TrackingDefault()
        let first = ProtectionPolicy()
        let second = ProtectionPolicy()
        let privateSession = ProtectionPolicy()
        first.useOrdinaryDefault(preference)
        second.useOrdinaryDefault(preference)
        let site = "shop.example"
        let address = try #require(URL(string: "https://shop.example/").flatMap(WebAddress.init))
        let http = try #require(URL(string: "http://shop.example/").flatMap(WebAddress.init))
        #expect(first.rules(site) == DocumentProtection(extraTracking: false))
        #expect(second.rules(site) == DocumentProtection(extraTracking: false))
        #expect(privateSession.rules(site) == DocumentProtection())
        #expect(first.document(address, isolated: true) == DocumentProtection())
        #expect(first.document(http, isolated: false) == DocumentProtection())
        #expect(first.canResume(site))
        let originalRevision = second.revision

        first.set(site, to: DocumentProtection(extraTracking: false, hardened: true))
        preference.enabled = true
        #expect(first.rules(site) == DocumentProtection(hardened: true))
        #expect(second.rules(site) == DocumentProtection())
        #expect(!second.canResume(site))
        #expect(!second.canResume(site, observedRevision: originalRevision))
        let loadedAfterOptIn = second.revision
        #expect(second.canResume(site, observedRevision: loadedAfterOptIn))
        first.set(site, to: DocumentProtection(extraTracking: false, hardened: true))
        #expect(first.rules(site) == DocumentProtection(extraTracking: false, hardened: true))
        #expect(second.rules(site) == DocumentProtection())
        #expect(first.document(address, isolated: true) == DocumentProtection(hardened: true))
        #expect(first.document(http, isolated: false) == DocumentProtection(hardened: true))

        preference.enabled = false
        preference.enabled = true
        #expect(!second.canResume(site))
        #expect(!second.canResume(site, observedRevision: loadedAfterOptIn))
        #expect(second.canResume(site, observedRevision: second.revision))
        #expect(first.rules(site).extraTracking == false)
        first.clear()
        #expect(first.rules(site) == DocumentProtection())
        #expect(privateSession.rules(site) == DocumentProtection())
        #expect(!first.canResume(site))
    }

    @Test @MainActor func `The privacy policy preserves stronger modes and reports a missing switch`() {
        let prefs = WKWebpagePreferences()
        let unavailable = PrivateWebKit(selectors: .init(setNetworkConnectionIntegrityPolicy: "_missingPlumeSetter:"))
        let defaultPolicy = DocumentProtection()
        let hardened = DocumentProtection(hardened: true)
        let relaxed = DocumentProtection(fingerprinting: false)
        #expect(!defaultPolicy.apply(to: prefs, bridge: unavailable).isApplied)
        #expect(!relaxed.meets(defaultPolicy))
        #expect(!defaultPolicy.meets(hardened))
        #expect(hardened.meets(defaultPolicy))
        if #available(macOS 26.4, *) {
            #expect(hardened.apply(to: prefs).isApplied)
            #expect(prefs.securityRestrictionMode != .none)
            #expect(defaultPolicy.apply(to: prefs).isApplied)
            #expect(prefs.securityRestrictionMode != .none)
        }
        let store = ProtectionPolicy()
        store.set("birds.example", to: hardened)
        #expect(!store.canResume("birds.example"))
        #expect(store.canResume("birds.example:8443"))
        #expect(ProtectionPolicy().rules("birds.example") == defaultPolicy)
        store.clear()
        #expect(store.rules("birds.example") == defaultPolicy)
        #expect(!store.canResume("birds.example"))
    }

    @Test @MainActor func `Audio and canvas output vary by top site and temporary session`() async throws {
        let first = try #require(URL(string: "https://alpha.example/"))
        let second = try #require(URL(string: "https://beta.example/"))
        @MainActor func sample(_ url: URL, in harness: WebViewHarness) async throws -> [String] {
            try await harness.load(.canvas, url: url)
            let value = try await harness.webView.callAsyncJavaScript(
                """
                const audio = new OfflineAudioContext(1, 44100, 44100);
                const source = audio.createOscillator();
                source.type = "triangle";
                source.frequency.value = 10000;
                const limit = audio.createDynamicsCompressor();
                source.connect(limit);
                limit.connect(audio.destination);
                source.start();
                const output = await audio.startRendering();
                const samples = output.getChannelData(0).slice(3500, 8000);
                const art = document.createElement("canvas");
                art.getContext("2d").fillText("Field notes", 15, 20);
                return [samples.join(","), art.toDataURL()];
                """, arguments: [:], in: nil, contentWorld: .defaultClient)
            let readings = try #require(value as? [String])
            try #require(readings.count == 2 && readings.allSatisfy { !$0.isEmpty })
            return readings
        }
        @MainActor func fresh() throws -> WebViewHarness {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            try #require(DocumentProtection().apply(to: configuration.defaultWebpagePreferences).isApplied)
            return WebViewHarness(configuration: configuration)
        }
        let session = try fresh()
        let a = try await sample(first, in: session)
        let b = try await sample(second, in: session)
        let c = try await sample(first, in: fresh())
        for i in a.indices {
            #expect(a[i] != b[i])
            #expect(a[i] != c[i])
        }
    }

    @Test @MainActor func `Two saved pages on different origins get different canvas fingerprints when protected`()
        async throws
    {
        let bridge = PrivateWebKit.live
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(.plumeDefault, on: configuration.defaultWebpagePreferences)
                == .applied)

        let harness = WebViewHarness(configuration: configuration)
        let canvasScript = """
            (() => {
              const c = document.createElement('canvas');
              c.width = 200; c.height = 50;
              const ctx = c.getContext('2d');
              ctx.fillStyle = '#f60'; ctx.fillRect(10, 10, 100, 30);
              ctx.fillStyle = '#069'; ctx.font = '16px sans-serif';
              ctx.fillText('Plume fingerprint fixture', 12, 32);
              return c.toDataURL();
            })()
            """

        try await harness.load(.canvas, url: try #require(URL(string: "https://alpha.example/")))
        let alphaCanvas = try await harness.evaluateString(canvasScript)

        try await harness.load(.canvas, url: try #require(URL(string: "https://beta.example/")))
        let betaCanvas = try await harness.evaluateString(canvasScript)

        #expect(alphaCanvas.hasPrefix("data:image/png;base64,"))
        #expect(betaCanvas.hasPrefix("data:image/png;base64,"))
        #expect(alphaCanvas != betaCanvas)

        // Confirm that with the policy disabled, the same two origins produce identical canvas output.
        let unprotectedConfiguration = WKWebViewConfiguration()
        unprotectedConfiguration.websiteDataStore = .nonPersistent()
        #expect(
            bridge.setNetworkConnectionIntegrityPolicy(
                .disabled, on: unprotectedConfiguration.defaultWebpagePreferences)
                == .applied)
        let unprotectedHarness = WebViewHarness(configuration: unprotectedConfiguration)
        try await unprotectedHarness.load(.canvas, url: try #require(URL(string: "https://alpha.example/")))
        let unprotectedAlpha = try await unprotectedHarness.evaluateString(canvasScript)
        try await unprotectedHarness.load(.canvas, url: try #require(URL(string: "https://beta.example/")))
        let unprotectedBeta = try await unprotectedHarness.evaluateString(canvasScript)
        #expect(unprotectedAlpha == unprotectedBeta)
    }

    @available(macOS 27.3, *)
    @Test @MainActor
    func `Adaptive dark mode darkens a light page, respects per-site opt-out, and leaves dark pages unchanged`()
        async throws
    {
        let bridge = PrivateWebKit.live
        let harness = try darkAppearanceHarness(adaptiveDarkMode: true)
        let original = try darkAppearanceHarness(adaptiveDarkMode: false)
        let lightURL = try #require(URL(string: "https://light.example/"))
        let darkURL = try #require(URL(string: "https://dark.example/"))
        try await harness.load(.light, url: lightURL)
        let darkened = try await harness.renderedColors()
        #expect(darkened.background.luminance < 0.4)
        #expect(darkened.text.luminance > darkened.background.luminance)
        #expect(darkened.contrast >= 4.5)
        #expect(bridge.predominantPageAppearance(of: harness.webView) == .light)

        harness.forceDisableAdaptiveDarkMode = true
        try await harness.load(.light, url: lightURL)
        #expect(harness.optOutResult == .applied)
        let optedOut = try await harness.renderedColors()
        #expect(optedOut.background.luminance > 0.9)

        harness.forceDisableAdaptiveDarkMode = false
        try await original.load(.darkColorScheme, url: darkURL)
        let nativeDark = try await original.renderedColors()
        try await harness.load(.darkColorScheme, url: darkURL)
        let nativeDarkWithAdaptation = try await harness.renderedColors()
        #expect(nativeDark.background.luminance < 0.25)
        #expect(nativeDark == nativeDarkWithAdaptation)
        #expect(bridge.predominantPageAppearance(of: harness.webView) == .darkColorScheme)

        try await original.load(.darkCSS, url: darkURL)
        let darkCSS = try await original.renderedColors()
        try await harness.load(.darkCSS, url: darkURL)
        let darkCSSWithAdaptation = try await harness.renderedColors()
        #expect(darkCSS.background.luminance < 0.25)
        #expect(darkCSS == darkCSSWithAdaptation)
        #expect(bridge.predominantPageAppearance(of: harness.webView) == .dark)
    }

    @MainActor private func darkAppearanceHarness(adaptiveDarkMode: Bool) throws -> WebViewHarness {
        let bridge = PrivateWebKit.live
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        try #require(bridge.setAdaptiveDarkModeEnabled(adaptiveDarkMode, on: configuration.preferences) == .applied)
        try #require(bridge.setDetectsPredominantPageAppearance(true, on: configuration.preferences) == .applied)
        return WebViewHarness(configuration: configuration)
    }

}

private nonisolated final class ProbeCalls: Sendable {
    let count = Atomic<Int>(0)
}

private final class TestPreferences: WKPreferences {
    @objc dynamic var testAdaptiveDarkMode = false

    @objc dynamic var byteValue: Int8 = 0
}

private final class NarrowWebpagePreferences: WKWebpagePreferences {
    @objc dynamic var integerValue: UInt32 = 0
}

private final class ResolverPreferences: WKPreferences {
    nonisolated override class func resolveInstanceMethod(_ selector: Selector!) -> Bool {
        if selector == NSSelectorFromString("_plumeMissingSetAdaptiveDarkMode:") {
            Issue.record("Checking for a missing switch ran the Objective-C resolver.")
        }
        return super.resolveInstanceMethod(selector)
    }
}

private final class UnrestorablePreferences: WKWebpagePreferences {
    private(set) var writes: [UInt] = []
    @objc dynamic private(set) var policy = PrivateWebKit.NetworkConnectionIntegrityPolicy.plumeDefault.rawValue

    @objc dynamic func writePolicy(_ value: UInt) {
        writes.append(value)
        policy = PrivateWebKit.NetworkConnectionIntegrityPolicy.disabled.rawValue
    }
}

private enum Fixture: String {
    case canvas = "PrivateWebKitCanvas"
    case light = "PrivateWebKitLight"
    case darkColorScheme = "PrivateWebKitDarkColorScheme"
    case darkCSS = "PrivateWebKitDarkCSS"
}

/// Offscreen `WKWebView` test harness that loads local HTML fixtures without network access.
@MainActor
private final class WebViewHarness: NSObject, WKNavigationDelegate {
    let window: NSWindow
    let webView: WKWebView
    var forceDisableAdaptiveDarkMode = false
    private(set) var optOutResult: PrivateWebKit.SwitchResult?
    private var navigationContinuation: CheckedContinuation<Void, any Error>?

    init(configuration: WKWebViewConfiguration) {
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        window = NSWindow.fixture(frame, style: .titled)
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.appearance = NSAppearance(named: .darkAqua)
        window.contentView = webView
        super.init()
        webView.navigationDelegate = self
    }

    isolated deinit {
        webView.navigationDelegate = nil
        webView.stopLoading()
        window.closeFixture()
    }

    func load(_ fixture: Fixture, url: URL) async throws {
        let bundle = Bundle(for: WebViewHarness.self)
        let page = try #require(bundle.url(forResource: fixture.rawValue, withExtension: "html"))
        let html = try Data(contentsOf: page)
        optOutResult = nil
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/html; charset=utf-8"])
        else {
            throw HarnessError.invalidResponse
        }
        try await withCheckedThrowingContinuation { continuation in
            navigationContinuation = continuation
            webView.loadSimulatedRequest(URLRequest(url: url), response: response, responseData: html)
        }
    }

    func evaluateString(_ script: String) async throws -> String {
        let value = try await webView.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient)
        guard let text = value as? String else { throw HarnessError.unexpectedJavaScriptResult }
        return text
    }

    func renderedColors() async throws -> RenderedColors {
        let image = try await webView.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
            let color = bitmap.colorAt(x: bitmap.pixelsWide - 20, y: bitmap.pixelsHigh - 20)?.usingColorSpace(.sRGB)
        else {
            throw HarnessError.snapshotFailed
        }
        let background = RenderedColor(color)
        var text = background
        // The fixture draws only text in this region. The pixel farthest from the background samples ink inside a glyph.
        for y in stride(from: 0, to: bitmap.pixelsHigh / 3, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide / 2, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                    throw HarnessError.snapshotFailed
                }
                let sample = RenderedColor(color)
                if abs(sample.luminance - background.luminance) > abs(text.luminance - background.luminance) {
                    text = sample
                }
            }
        }
        return RenderedColors(text: text, background: background)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if forceDisableAdaptiveDarkMode {
            optOutResult = PrivateWebKit.live.setForceDisableAdaptiveDarkMode(true, on: preferences)
        }
        decisionHandler(.allow, preferences)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navigationContinuation?.resume(throwing: HarnessError.webContentTerminated)
        navigationContinuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        navigationContinuation?.resume()
        navigationContinuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        navigationContinuation?.resume(throwing: error)
        navigationContinuation = nil
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        navigationContinuation?.resume(throwing: error)
        navigationContinuation = nil
    }
}

private struct RenderedColors: Equatable {
    let text: RenderedColor
    let background: RenderedColor

    var contrast: Double {
        (max(text.luminance, background.luminance) + 0.05) / (min(text.luminance, background.luminance) + 0.05)
    }
}

private struct RenderedColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    init(_ color: NSColor) {
        red = Double(color.redComponent)
        green = Double(color.greenComponent)
        blue = Double(color.blueComponent)
    }

    var luminance: Double {
        0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    private func linear(_ component: Double) -> Double {
        component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
    }
}

private enum HarnessError: Error {
    case invalidResponse
    case unexpectedJavaScriptResult
    case snapshotFailed
    case webContentTerminated
}
