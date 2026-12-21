import Foundation
import ObjectiveC
import WebKit
import os

extension WebKitPage {
    /// Refuses the older delegate request on systems without the public geolocation delegate.
    ///
    /// WebKit checks for this optional callback. Plume never invokes a private method.
    /// If both callbacks are present the public one takes precedence.
    ///
    /// - Parameters:
    ///   - webView: The requesting view.
    ///   - origin: The top-level origin.
    ///   - frame: The requesting frame.
    ///   - decision: Receives a denial on every call.
    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func denyLegacyLocation(
        _ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo,
        decision: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decision(.deny)
    }
}

/// Safe, runtime-checked access to the private WebKit switches approved for Plume.
///
/// This is the only file in Plume allowed to invoke private WebKit selectors. Every selector is verified for both existence
/// and exact Objective-C method type encoding before invocation, and every setter returns a non-discardable ``SwitchResult``
/// so a removed or changed private switch never crashes and never lowers protection silently.
nonisolated struct PrivateWebKit: Sendable, Equatable {
    /// Best-effort menu identifiers.
    ///
    /// Unrecognized versions still get an independent native save action.
    static func downloadMenuIdentifier(image: Bool) -> String {
        image ? "WKMenuItemIdentifierDownloadImage" : "WKMenuItemIdentifierDownloadLinkedFile"
    }

    /// Objective-C selector names for Plume's private WebKit switches.
    ///
    /// Tests inject custom selector names to verify missing-switch and mismatched-signature fallbacks without mutating
    /// WebKit classes.
    nonisolated struct Selectors: Sendable, Equatable {
        /// Setter selector on preferences for adaptive dark mode.
        let setAdaptiveDarkMode: String
        /// Getter selector on preferences for adaptive dark mode.
        let getAdaptiveDarkMode: String
        /// Setter selector on webpage preferences that disables adaptive dark mode for one navigation.
        let setForceDisableAdaptiveDarkMode: String
        /// Getter selector on webpage preferences that reports per-navigation adaptive dark mode opt-out.
        let getForceDisableAdaptiveDarkMode: String
        /// Setter selector on preferences that enables predominant page appearance detection.
        let setDetectsPredominantPageAppearance: String
        /// Getter selector on preferences that reports predominant page appearance detection state.
        let getDetectsPredominantPageAppearance: String
        /// Getter selector on a web view that returns the detected predominant page appearance.
        let getPredominantPageAppearance: String
        /// Setter selector on webpage preferences for the advanced privacy and fingerprinting bitmask.
        let setNetworkConnectionIntegrityPolicy: String
        /// Getter selector on webpage preferences for the advanced privacy and fingerprinting bitmask.
        let getNetworkConnectionIntegrityPolicy: String

        /// The production selector names verified against WebKit on macOS 27.3.
        static let live = Self()

        /// Creates a selector table, defaulting every entry to its live WebKit selector name.
        init(
            setAdaptiveDarkMode: String = "_setAXCustomColorModeEnabled:",
            getAdaptiveDarkMode: String = "_axCustomColorModeEnabled",
            setForceDisableAdaptiveDarkMode: String = "_setForceDisableAXCustomColorMode:",
            getForceDisableAdaptiveDarkMode: String = "_forceDisableAXCustomColorMode",
            setDetectsPredominantPageAppearance: String = "_setDetectsPredominantPageAppearance:",
            getDetectsPredominantPageAppearance: String = "_detectsPredominantPageAppearance",
            getPredominantPageAppearance: String = "_predominantPageAppearance",
            setNetworkConnectionIntegrityPolicy: String = "_setNetworkConnectionIntegrityPolicy:",
            getNetworkConnectionIntegrityPolicy: String = "_networkConnectionIntegrityPolicy"
        ) {
            self.setAdaptiveDarkMode = setAdaptiveDarkMode
            self.getAdaptiveDarkMode = getAdaptiveDarkMode
            self.setForceDisableAdaptiveDarkMode = setForceDisableAdaptiveDarkMode
            self.getForceDisableAdaptiveDarkMode = getForceDisableAdaptiveDarkMode
            self.setDetectsPredominantPageAppearance = setDetectsPredominantPageAppearance
            self.getDetectsPredominantPageAppearance = getDetectsPredominantPageAppearance
            self.getPredominantPageAppearance = getPredominantPageAppearance
            self.setNetworkConnectionIntegrityPolicy = setNetworkConnectionIntegrityPolicy
            self.getNetworkConnectionIntegrityPolicy = getNetworkConnectionIntegrityPolicy
        }
    }

    /// Outcome of applying a private WebKit switch.
    ///
    /// Callers must inspect this value so a missing switch turns its feature off cleanly and warns the user instead of
    /// silently leaving a protection disabled.
    nonisolated enum SwitchResult: Sendable, Equatable {
        /// The switch existed with the expected signature and the requested value was applied.
        case applied
        /// The switch was missing, had an unexpected Objective-C type encoding, or failed read-back verification.
        case unavailable(selector: String)
        /// WebKit failed to restore the previous protection, so these preferences cannot be used for navigation.
        case restorationFailed(selector: String)

        /// Whether the switch was applied successfully.
        var isApplied: Bool {
            self == .applied
        }
    }

    /// Snapshot of which private WebKit switches are available on the current macOS version.
    nonisolated struct Capabilities: Sendable, Equatable {
        /// Whether global adaptive dark mode is available.
        let adaptiveDarkMode: Bool
        /// Whether per-navigation adaptive dark mode opt-out is available.
        let forceDisableAdaptiveDarkMode: Bool
        /// Whether predominant page appearance detection is available.
        let predominantPageAppearance: Bool
        /// Whether advanced privacy and fingerprinting protection is available.
        let fingerprintingProtection: Bool

        /// Whether every private WebKit switch Plume uses is available.
        var isAllAvailable: Bool {
            adaptiveDarkMode && forceDisableAdaptiveDarkMode && predominantPageAppearance && fingerprintingProtection
        }
    }

    /// Bitmask flags for WebKit's private network connection integrity and fingerprinting policy.
    ///
    /// Verified directly against `WKWebpagePreferencesPrivate.h` and `WKWebpagePreferences.mm` in WebKit's open-source tree:
    /// each bit maps to a corresponding flag in `WebCore::AdvancedPrivacyProtections`.
    nonisolated struct NetworkConnectionIntegrityPolicy: OptionSet, Sendable, Equatable {
        /// The bits represented by this set of policy flags.
        let rawValue: UInt

        /// Creates a policy option set from a raw bitmask value.
        init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        /// A request to clear Plume's four flags while keeping other protections.
        static let disabled = Self([])
        /// Baseline privacy protections enabled for the navigation.
        ///
        /// Bit `1 << 0` (`_WKWebsiteNetworkConnectionIntegrityPolicyEnabled`), mapped to
        /// `WebCore::AdvancedPrivacyProtections::BaselineProtections`.
        static let baselineProtections = Self(rawValue: 1 << 0)
        /// Canvas, audio, and hardware fingerprinting noise protection.
        ///
        /// Bit `1 << 6` (`_WKWebsiteNetworkConnectionIntegrityPolicyEnhancedTelemetry`), mapped to
        /// `WebCore::AdvancedPrivacyProtections::FingerprintingProtections`.
        static let fingerprintingProtections = Self(rawValue: 1 << 6)
        /// Enhanced network privacy protections for page requests.
        ///
        /// Bit `1 << 7` (`_WKWebsiteNetworkConnectionIntegrityPolicyRequestValidation`), mapped to
        /// `WebCore::AdvancedPrivacyProtections::EnhancedNetworkPrivacy`.
        static let enhancedNetworkPrivacy = Self(rawValue: 1 << 7)
        /// Removal of known tracking query parameters from links.
        ///
        /// Bit `1 << 8` (`_WKWebsiteNetworkConnectionIntegrityPolicySanitizeLookalikeCharacters`), mapped to
        /// `WebCore::AdvancedPrivacyProtections::LinkDecorationFiltering`.
        static let linkDecorationFiltering = Self(rawValue: 1 << 8)

        /// The combined privacy protection set Plume enables by default.
        ///
        /// Combines bits `1 | 64 | 128 | 256` (`449`): ``baselineProtections``, ``fingerprintingProtections``,
        /// ``enhancedNetworkPrivacy``, and ``linkDecorationFiltering``.
        static let plumeDefault: Self = [
            .baselineProtections,
            .fingerprintingProtections,
            .enhancedNetworkPrivacy,
            .linkDecorationFiltering,
        ]
    }

    /// Predominant visual appearance detected by WebKit for the currently loaded page.
    nonisolated enum PredominantPageAppearance: Int, Sendable, Equatable {
        /// No page appearance has been detected yet.
        case unknown = 0
        /// The page renders predominantly light content.
        case light = 1
        /// The page renders predominantly dark content without declaring a dark color scheme.
        case dark = 2
        /// The page renders dark content using a native dark color scheme.
        case darkColorScheme = 3

        /// Whether the page is already dark and should be left unchanged by adaptive dark mode.
        var isDark: Bool {
            self == .dark || self == .darkColorScheme
        }
    }

    /// Actor that checks private WebKit capabilities once per app launch, off the main actor.
    actor LaunchProbe {
        private let check: @Sendable () -> Capabilities
        private var cached: Capabilities?

        /// Creates a launch probe with a synchronous capability check.
        ///
        /// - Parameter check: The lookup to run once on the launch actor.
        init(check: @escaping @Sendable () -> Capabilities) {
            self.check = check
        }

        /// Returns the cached capabilities, probing the Objective-C runtime once off the main actor on first call.
        func capabilities() -> Capabilities {
            if let cached { return cached }
            // Executing synchronously on this actor runs off the main actor and prevents concurrent reentrant probes.
            let result = check()
            cached = result
            return result
        }
    }

    /// The shared production bridge using live WebKit selector names.
    static let live = Self()

    /// The shared launch probe that checks live capabilities once off the main actor.
    static let launchProbe = LaunchProbe {
        let signposter = OSSignposter(subsystem: "Plume", category: .pointsOfInterest)
        return signposter.withIntervalSignpost("WebKit capability lookup") {
            live.checkCapabilities()
        }
    }

    /// The selector table used by this bridge.
    let selectors: Selectors

    /// Creates a private WebKit bridge with the specified selector table.
    ///
    /// - Parameter selectors: Selector names to resolve at runtime. Defaults to ``Selectors/live``.
    init(selectors: Selectors = .live) {
        self.selectors = selectors
    }

    /// Checks synchronously which private WebKit switches exist with expected type encodings.
    ///
    /// Prefer ``probeCapabilities()`` or ``LaunchProbe/capabilities()`` at app startup so probing stays off the launch path.
    ///
    /// - Returns: A ``Capabilities`` snapshot describing each switch.
    func checkCapabilities() -> Capabilities {
        Capabilities(
            adaptiveDarkMode:
                RuntimeMethod.hasBoolSetter(on: WKPreferences.self, selectorName: selectors.setAdaptiveDarkMode)
                && RuntimeMethod.hasBoolGetter(on: WKPreferences.self, selectorName: selectors.getAdaptiveDarkMode),
            forceDisableAdaptiveDarkMode:
                RuntimeMethod.hasBoolSetter(
                    on: WKWebpagePreferences.self, selectorName: selectors.setForceDisableAdaptiveDarkMode)
                && RuntimeMethod.hasBoolGetter(
                    on: WKWebpagePreferences.self, selectorName: selectors.getForceDisableAdaptiveDarkMode),
            predominantPageAppearance:
                RuntimeMethod.hasBoolSetter(
                    on: WKPreferences.self, selectorName: selectors.setDetectsPredominantPageAppearance)
                && RuntimeMethod.hasBoolGetter(
                    on: WKPreferences.self, selectorName: selectors.getDetectsPredominantPageAppearance)
                && RuntimeMethod.hasIntGetter(
                    on: WKWebView.self, selectorName: selectors.getPredominantPageAppearance),
            fingerprintingProtection:
                RuntimeMethod.hasUIntSetter(
                    on: WKWebpagePreferences.self, selectorName: selectors.setNetworkConnectionIntegrityPolicy)
                && RuntimeMethod.hasUIntGetter(
                    on: WKWebpagePreferences.self, selectorName: selectors.getNetworkConnectionIntegrityPolicy)
        )
    }

    /// Probes private WebKit switch availability off the main actor.
    ///
    /// - Returns: A ``Capabilities`` snapshot describing each switch on the running system.
    @concurrent
    func probeCapabilities() async -> Capabilities {
        checkCapabilities()
    }

    /// Sets WebKit’s explicit allow or deny policy for a single top-level navigation.
    ///
    /// - Parameters:
    ///   - allowed: True only for a site with a playback exception.
    ///   - preferences: Fresh preferences for this navigation.
    /// - Returns: The verified result. Unavailable switches leave the gesture requirement in place.
    @MainActor
    func setAutoplay(_ allowed: Bool, on preferences: WKWebpagePreferences) -> SwitchResult {
        RuntimeMethod.setAutoplay(
            allowed, on: preferences, setterName: "_setAutoplayPolicy:", getterName: "_autoplayPolicy")
    }

    /// Sends a verified deny policy to the live document without replacing its other preferences.
    ///
    /// - Parameters:
    ///   - view: The web view of the committed document.
    ///   - preferences: Its exact preferences from the main-frame navigation decision.
    /// - Returns: Whether the verified policy update was sent to WebKit. An unavailable update requires a reload.
    @MainActor
    func revokeAutoplay(in view: WKWebView, preferences: WKWebpagePreferences) -> SwitchResult {
        let selector = "_updateWebpagePreferences:"
        guard RuntimeMethod.callBoolGetter(on: view, selectorName: "_isSuspended") == false,
            RuntimeMethod.callBoolGetter(on: view, selectorName: "_isClosed") == false,
            RuntimeMethod.hasNilObject(on: preferences, selectorName: "_websiteDataStore"),
            RuntimeMethod.hasNilObject(on: preferences, selectorName: "_userContentController")
        else { return .unavailable(selector: selector) }
        let result = setAutoplay(false, on: preferences)
        guard result.isApplied else { return result }
        return RuntimeMethod.updatePreferences(preferences, on: view, selectorName: selector)
    }

    /// Reads whether these preferences explicitly deny automatic media playback.
    ///
    /// - Parameter preferences: The default or per-navigation preferences to inspect.
    /// - Returns: Nil when the private getter cannot be verified.
    @MainActor
    func deniesAutoplay(on preferences: WKWebpagePreferences) -> Bool? {
        RuntimeMethod.callIntGetter(on: preferences, selectorName: "_autoplayPolicy").map { $0 == 3 }
    }

    /// Disables peer connections before navigation when WebKit cannot guarantee the requested route.
    ///
    /// - Parameter preferences: The view's preferences, never shared with a direct space.
    /// - Returns: Success only after checking both Objective-C signatures and reading the switch back.
    @MainActor func disablePeerConnections(on preferences: WKPreferences) -> SwitchResult {
        RuntimeMethod.applyBool(
            false, on: preferences, setterName: "_setPeerConnectionEnabled:", getterName: "_peerConnectionEnabled")
    }

    /// Enables or disables WebKit's adaptive dark mode on a preferences object.
    ///
    /// WebKit also darkens pages in light mode when this is enabled, so callers must enable it only while macOS is in dark
    /// appearance.
    ///
    /// - Parameters:
    ///   - enabled: Whether adaptive dark mode should be enabled.
    ///   - preferences: The `WKPreferences` instance to update.
    /// - Returns: ``SwitchResult/applied`` when the switch succeeded and read back as expected, or ``SwitchResult/unavailable(selector:)``.
    @MainActor
    func setAdaptiveDarkModeEnabled(_ enabled: Bool, on preferences: WKPreferences) -> SwitchResult {
        RuntimeMethod.applyBool(
            enabled, on: preferences, setterName: selectors.setAdaptiveDarkMode,
            getterName: selectors.getAdaptiveDarkMode
        )
    }

    /// Reads whether adaptive dark mode is enabled on a preferences object.
    ///
    /// - Parameter preferences: The `WKPreferences` instance to inspect.
    /// - Returns: The switch value, or `nil` if the private getter is unavailable.
    @MainActor
    func isAdaptiveDarkModeEnabled(on preferences: WKPreferences) -> Bool? {
        RuntimeMethod.callBoolGetter(on: preferences, selectorName: selectors.getAdaptiveDarkMode)
    }

    /// Sets whether adaptive dark mode is force-disabled for a single navigation's webpage preferences.
    ///
    /// - Parameters:
    ///   - disabled: `true` to keep the site's original colors; `false` to allow adaptive dark mode.
    ///   - webpagePreferences: The `WKWebpagePreferences` instance for the navigation.
    /// - Returns: ``SwitchResult/applied`` when the switch succeeded and read back as expected, or ``SwitchResult/unavailable(selector:)``.
    @MainActor
    func setForceDisableAdaptiveDarkMode(
        _ disabled: Bool, on webpagePreferences: WKWebpagePreferences
    ) -> SwitchResult {
        RuntimeMethod.applyBool(
            disabled, on: webpagePreferences, setterName: selectors.setForceDisableAdaptiveDarkMode,
            getterName: selectors.getForceDisableAdaptiveDarkMode)
    }

    /// Reads whether adaptive dark mode is force-disabled on a webpage preferences object.
    ///
    /// - Parameter webpagePreferences: The `WKWebpagePreferences` instance to inspect.
    /// - Returns: The switch value, or `nil` if the private getter is unavailable.
    @MainActor
    func isAdaptiveDarkModeForceDisabled(on webpagePreferences: WKWebpagePreferences) -> Bool? {
        RuntimeMethod.callBoolGetter(on: webpagePreferences, selectorName: selectors.getForceDisableAdaptiveDarkMode)
    }

    /// Enables or disables detection of each page's predominant light or dark appearance.
    ///
    /// - Parameters:
    ///   - enabled: Whether WebKit should analyze loaded pages for predominant appearance.
    ///   - preferences: The `WKPreferences` instance to update.
    /// - Returns: ``SwitchResult/applied`` when the switch succeeded and read back as expected, or ``SwitchResult/unavailable(selector:)``.
    @MainActor
    func setDetectsPredominantPageAppearance(_ enabled: Bool, on preferences: WKPreferences) -> SwitchResult {
        RuntimeMethod.applyBool(
            enabled, on: preferences, setterName: selectors.setDetectsPredominantPageAppearance,
            getterName: selectors.getDetectsPredominantPageAppearance)
    }

    /// Reads whether predominant page appearance detection is enabled on a preferences object.
    ///
    /// - Parameter preferences: The `WKPreferences` instance to inspect.
    /// - Returns: The switch value, or `nil` if the private getter is unavailable.
    @MainActor
    func detectsPredominantPageAppearance(on preferences: WKPreferences) -> Bool? {
        RuntimeMethod.callBoolGetter(on: preferences, selectorName: selectors.getDetectsPredominantPageAppearance)
    }

    /// Reads WebKit's detected predominant appearance for a web view's current page.
    ///
    /// - Parameter webView: The `WKWebView` to inspect after a page has rendered.
    /// - Returns: The detected ``PredominantPageAppearance``, or `nil` if the private getter is unavailable or returned an unrecognized raw value.
    @MainActor
    func predominantPageAppearance(of webView: WKWebView) -> PredominantPageAppearance? {
        guard let raw = RuntimeMethod.callIntGetter(on: webView, selectorName: selectors.getPredominantPageAppearance)
        else {
            return nil
        }
        return PredominantPageAppearance(rawValue: raw)
    }

    /// Applies WebKit's advanced privacy and fingerprinting policy bitmask to webpage preferences.
    ///
    /// Existing flags outside ``NetworkConnectionIntegrityPolicy/plumeDefault`` stay set, including HTTPS-only.
    /// If a mismatched write changed the policy, the bridge restores the previous value and checks it again. The
    /// caller must abandon navigation with these preferences if restoration fails.
    ///
    /// - Parameters:
    ///   - policy: The privacy protection flags to apply.
    ///   - webpagePreferences: The `WKWebpagePreferences` instance to update.
    /// - Returns: ``SwitchResult/applied`` for a verified write, ``SwitchResult/unavailable(selector:)`` if the policy
    ///   could not be applied, or ``SwitchResult/restorationFailed(selector:)`` if WebKit left an unverified policy.
    @MainActor
    func setNetworkConnectionIntegrityPolicy(
        _ policy: NetworkConnectionIntegrityPolicy, on webpagePreferences: WKWebpagePreferences
    ) -> SwitchResult {
        RuntimeMethod.applyUInt(
            policy.rawValue, replacing: NetworkConnectionIntegrityPolicy.plumeDefault.rawValue,
            on: webpagePreferences, setterName: selectors.setNetworkConnectionIntegrityPolicy,
            getterName: selectors.getNetworkConnectionIntegrityPolicy)
    }

    /// Reads WebKit's active network connection integrity and fingerprinting policy from webpage preferences.
    ///
    /// - Parameter webpagePreferences: The `WKWebpagePreferences` instance to inspect.
    /// - Returns: The active ``NetworkConnectionIntegrityPolicy``, or `nil` if the private getter is unavailable.
    @MainActor
    func networkConnectionIntegrityPolicy(on webpagePreferences: WKWebpagePreferences)
        -> NetworkConnectionIntegrityPolicy?
    {
        guard
            let raw = RuntimeMethod.callUIntGetter(
                on: webpagePreferences, selectorName: selectors.getNetworkConnectionIntegrityPolicy)
        else {
            return nil
        }
        return NetworkConnectionIntegrityPolicy(rawValue: raw)
    }
}

/// Validates Objective-C instance method existence and type encodings before invoking private IMPs.
///
/// All `unsafe` runtime calls in Plume's private WebKit bridge are confined here. Every call checks both argument count
/// and Objective-C return/argument type encodings before casting the function pointer so a future WebKit signature change
/// fails safely instead of crashing.
private nonisolated enum RuntimeMethod {
    // Both Apple silicon variants encode Objective-C BOOL as C bool.
    private static let boolEncodings: Set<String> = ["B"]
    private static let intEncodings: Set<String> = ["q"]
    private static let uintEncodings: Set<String> = ["Q"]

    static func hasBoolSetter(on cls: AnyClass, selectorName: String) -> Bool {
        unsafe validatedMethod(on: cls, selectorName: selectorName, returnTypes: ["v"], argumentTypes: [boolEncodings])
            != nil
    }

    static func hasBoolGetter(on cls: AnyClass, selectorName: String) -> Bool {
        unsafe validatedMethod(on: cls, selectorName: selectorName, returnTypes: boolEncodings, argumentTypes: [])
            != nil
    }

    static func hasIntGetter(on cls: AnyClass, selectorName: String) -> Bool {
        unsafe validatedMethod(on: cls, selectorName: selectorName, returnTypes: intEncodings, argumentTypes: []) != nil
    }

    static func hasUIntSetter(on cls: AnyClass, selectorName: String) -> Bool {
        unsafe validatedMethod(on: cls, selectorName: selectorName, returnTypes: ["v"], argumentTypes: [uintEncodings])
            != nil
    }

    static func hasUIntGetter(on cls: AnyClass, selectorName: String) -> Bool {
        unsafe validatedMethod(on: cls, selectorName: selectorName, returnTypes: uintEncodings, argumentTypes: [])
            != nil
    }

    /// Validates both setter and getter once, writes the boolean value, and verifies the read-back matches.
    @MainActor
    static func applyBool(
        _ value: Bool, on target: AnyObject, setterName: String, getterName: String
    ) -> PrivateWebKit.SwitchResult {
        let cls: AnyClass = type(of: target)
        guard
            let setter = unsafe validatedMethod(
                on: cls, selectorName: setterName, returnTypes: ["v"], argumentTypes: [boolEncodings])
        else {
            return .unavailable(selector: setterName)
        }
        guard
            let getter = unsafe validatedMethod(
                on: cls, selectorName: getterName, returnTypes: boolEncodings, argumentTypes: [])
        else {
            return .unavailable(selector: getterName)
        }
        typealias SetterFn = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        typealias GetterFn = @convention(c) (AnyObject, Selector) -> ObjCBool
        // Safe: `validatedMethod` confirmed the platform's Objective-C BOOL in both signatures.
        let setImpl = unsafe unsafeBitCast(setter.implementation, to: SetterFn.self)
        let getImpl = unsafe unsafeBitCast(getter.implementation, to: GetterFn.self)
        unsafe setImpl(target, setter.selector, ObjCBool(value))
        return unsafe getImpl(target, getter.selector).boolValue == value
            ? .applied : .unavailable(selector: getterName)
    }

    /// Applies the signed per-navigation autoplay value and verifies the result.
    @MainActor
    static func setAutoplay(
        _ allowed: Bool, on target: AnyObject, setterName: String, getterName: String
    ) -> PrivateWebKit.SwitchResult {
        let cls: AnyClass = type(of: target)
        guard
            let setter = unsafe validatedMethod(
                on: cls, selectorName: setterName, returnTypes: ["v"], argumentTypes: [intEncodings])
        else {
            return .unavailable(selector: setterName)
        }
        guard
            let getter = unsafe validatedMethod(
                on: cls, selectorName: getterName, returnTypes: intEncodings, argumentTypes: [])
        else {
            return .unavailable(selector: getterName)
        }
        typealias SetterFn = @convention(c) (AnyObject, Selector, Int) -> Void
        typealias GetterFn = @convention(c) (AnyObject, Selector) -> Int
        // Safe: `validatedMethod` confirmed `(id, SEL, int64_t) -> void` and `(id, SEL) -> int64_t` on `cls`.
        let setImpl = unsafe unsafeBitCast(setter.implementation, to: SetterFn.self)
        let getImpl = unsafe unsafeBitCast(getter.implementation, to: GetterFn.self)
        let previous = unsafe getImpl(target, getter.selector)
        // WKWebpagePreferencesPrivate.h declares Allow as 1 and Deny as 3.
        let policy = allowed ? 1 : 3
        if previous == policy { return .applied }
        unsafe setImpl(target, setter.selector, policy)
        let current = unsafe getImpl(target, getter.selector)
        guard current != policy else { return .applied }
        if current != previous {
            unsafe setImpl(target, setter.selector, previous)
            guard unsafe getImpl(target, getter.selector) == previous else {
                return .restorationFailed(selector: setterName)
            }
        }
        return .unavailable(selector: getterName)
    }

    /// Preserves flags outside the mask and verifies the full policy, restoring it on a mismatch.
    @MainActor
    static func applyUInt(
        _ value: UInt, replacing mask: UInt, on target: AnyObject, setterName: String, getterName: String
    ) -> PrivateWebKit.SwitchResult {
        let cls: AnyClass = type(of: target)
        guard
            let setter = unsafe validatedMethod(
                on: cls, selectorName: setterName, returnTypes: ["v"], argumentTypes: [uintEncodings])
        else {
            return .unavailable(selector: setterName)
        }
        guard
            let getter = unsafe validatedMethod(
                on: cls, selectorName: getterName, returnTypes: uintEncodings, argumentTypes: [])
        else {
            return .unavailable(selector: getterName)
        }
        typealias SetterFn = @convention(c) (AnyObject, Selector, UInt) -> Void
        typealias GetterFn = @convention(c) (AnyObject, Selector) -> UInt
        // Safe: `validatedMethod` confirmed `(id, SEL, uint64_t) -> void` and `(id, SEL) -> uint64_t` on `cls`.
        let setImpl = unsafe unsafeBitCast(setter.implementation, to: SetterFn.self)
        let getImpl = unsafe unsafeBitCast(getter.implementation, to: GetterFn.self)
        let previous = unsafe getImpl(target, getter.selector)
        let combined = (previous & ~mask) | value
        unsafe setImpl(target, setter.selector, combined)
        let current = unsafe getImpl(target, getter.selector)
        guard current != combined else { return .applied }
        // WebKit can discard unsupported bits while replacing the rest of the existing policy.
        if current != previous {
            unsafe setImpl(target, setter.selector, previous)
            guard unsafe getImpl(target, getter.selector) == previous else {
                return .restorationFailed(selector: setterName)
            }
        }
        return .unavailable(selector: getterName)
    }

    @MainActor
    static func hasNilObject(on target: AnyObject, selectorName: String) -> Bool {
        guard
            let resolved = unsafe validatedMethod(
                on: type(of: target), selectorName: selectorName, returnTypes: ["@"], argumentTypes: [])
        else { return false }
        typealias GetterFn = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        // Safe: the checked getter returns an Objective-C object with the usual unretained convention.
        let implementation = unsafe unsafeBitCast(resolved.implementation, to: GetterFn.self)
        return unsafe implementation(target, resolved.selector) == nil
    }

    @MainActor
    static func updatePreferences(
        _ preferences: WKWebpagePreferences, on view: WKWebView, selectorName: String
    ) -> PrivateWebKit.SwitchResult {
        guard
            let resolved = unsafe validatedMethod(
                on: type(of: view), selectorName: selectorName, returnTypes: ["v"], argumentTypes: [["@"]])
        else { return .unavailable(selector: selectorName) }
        typealias SetterFn = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        // Safe: the runtime confirmed the Objective-C object argument and void return type.
        let implementation = unsafe unsafeBitCast(resolved.implementation, to: SetterFn.self)
        unsafe implementation(view, resolved.selector, preferences)
        return .applied
    }

    @MainActor
    static func callBoolGetter(on target: AnyObject, selectorName: String) -> Bool? {
        guard
            let resolved = unsafe validatedMethod(
                on: type(of: target), selectorName: selectorName, returnTypes: boolEncodings, argumentTypes: [])
        else {
            return nil
        }
        typealias Function = @convention(c) (AnyObject, Selector) -> ObjCBool
        // Safe: `validatedMethod` confirmed the platform's Objective-C BOOL return value before casting `IMP`.
        let implementation = unsafe unsafeBitCast(resolved.implementation, to: Function.self)
        return unsafe implementation(target, resolved.selector).boolValue
    }

    @MainActor
    static func callIntGetter(on target: AnyObject, selectorName: String) -> Int? {
        guard
            let resolved = unsafe validatedMethod(
                on: type(of: target), selectorName: selectorName, returnTypes: intEncodings, argumentTypes: [])
        else {
            return nil
        }
        typealias Function = @convention(c) (AnyObject, Selector) -> Int
        // Safe: `validatedMethod` confirmed `(id, SEL) -> int64_t` on `type(of: target)` before casting `IMP`.
        let implementation = unsafe unsafeBitCast(resolved.implementation, to: Function.self)
        return unsafe implementation(target, resolved.selector)
    }

    @MainActor
    static func callUIntGetter(on target: AnyObject, selectorName: String) -> UInt? {
        guard
            let resolved = unsafe validatedMethod(
                on: type(of: target), selectorName: selectorName, returnTypes: uintEncodings, argumentTypes: [])
        else {
            return nil
        }
        typealias Function = @convention(c) (AnyObject, Selector) -> UInt
        // Safe: `validatedMethod` confirmed `(id, SEL) -> uint64_t` on `type(of: target)` before casting `IMP`.
        let implementation = unsafe unsafeBitCast(resolved.implementation, to: Function.self)
        return unsafe implementation(target, resolved.selector)
    }

    @unsafe private struct Resolved {
        let selector: Selector
        let implementation: IMP
    }

    @unsafe private static func validatedMethod(
        on cls: AnyClass, selectorName: String, returnTypes: Set<String>, argumentTypes: [Set<String>]
    ) -> Resolved? {
        let selector = NSSelectorFromString(selectorName)
        guard let method = unsafe declaredMethod(on: cls, selector: selector) else { return nil }
        let expectedArgumentCount = UInt32(2 + argumentTypes.count)
        guard unsafe method_getNumberOfArguments(method) == expectedArgumentCount else { return nil }

        // Safe: `method_copyReturnType` returns a NUL-terminated C string. The deferred cleanup frees it on scope exit.
        let returnPointer = unsafe method_copyReturnType(method)
        defer { unsafe free(returnPointer) }
        let returnType = unsafe String(cString: returnPointer)
        guard returnTypes.contains(returnType) else { return nil }

        for (offset, allowed) in argumentTypes.enumerated() {
            // Safe: `method_copyArgumentType` allocates a NUL-terminated C string for index `2 + offset` (after `self`, `_cmd`).
            guard let argPointer = unsafe method_copyArgumentType(method, UInt32(2 + offset)) else { return nil }
            defer { unsafe free(argPointer) }
            let argType = unsafe String(cString: argPointer)
            guard allowed.contains(argType) else { return nil }
        }

        return unsafe Resolved(selector: selector, implementation: method_getImplementation(method))
    }

    @unsafe private static func declaredMethod(on cls: AnyClass, selector: Selector) -> Method? {
        var nextClass: AnyClass? = cls
        while let candidate: AnyClass = nextClass {
            if let method = unsafe findMethod(declaredBy: candidate, selector: selector) {
                return unsafe method
            }
            nextClass = class_getSuperclass(candidate)
        }
        return nil
    }

    @unsafe private static func findMethod(declaredBy cls: AnyClass, selector: Selector) -> Method? {
        // Enumerating declared methods avoids running an Objective-C resolver on a selector miss.
        var count: UInt32 = 0
        guard let copied = unsafe class_copyMethodList(cls, &count) else { return nil }
        defer { unsafe free(copied) }
        for index in 0..<Int(count) {
            // Only the array is copied and needs freeing. The runtime owns each of its `count` methods.
            let method = unsafe copied[index]
            if unsafe method_getName(method) == selector { return unsafe method }
        }
        return nil
    }
}
