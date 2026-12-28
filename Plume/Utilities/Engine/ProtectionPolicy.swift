import Observation
import WebKit

/// The protections requested for one top-level document.
struct DocumentProtection: Equatable {
    /// Whether Plume requests extra tracking restrictions for forms, cookies and site storage.
    var extraTracking = true
    /// Whether Plume adds WebKit's fingerprinting protection.
    var fingerprinting = true
    /// Whether WebKit should use an isolated process without JavaScript JIT compilation.
    var hardened = false

    /// Applies additional protections while preserving all existing system requirements.
    ///
    /// - Parameters:
    ///   - preferences: The main navigation's preferences.
    ///   - bridge: Verified runtime access or a controlled missing API.
    /// - Returns: The verified switch result, with an unusable rollback reported separately.
    func apply(to preferences: WKWebpagePreferences, bridge: PrivateWebKit = .live) -> PrivateWebKit.SwitchResult {
        if #available(macOS 26.4, *), hardened, preferences.securityRestrictionMode == .none {
            preferences.securityRestrictionMode = .maximizeCompatibility
        }
        #if PLUME_STORE
            return .applied
        #else
            var requested: PrivateWebKit.NetworkConnectionIntegrityPolicy = .plumeDefault
            if !extraTracking { requested.remove(.baselineProtections) }
            if !fingerprinting { requested.remove(.fingerprintingProtections) }
            if !extraTracking || !fingerprinting,
                let original = bridge.networkConnectionIntegrityPolicy(on: preferences)
            {
                requested.formUnion(original)
            }
            return bridge.setNetworkConnectionIntegrityPolicy(requested, on: preferences)
        #endif
    }

    /// Checks that a redirect did not move to a site requiring stronger safeguards.
    ///
    /// - Parameter target: The destination's requirements.
    /// - Returns: False when the destination needs a new navigation.
    func meets(_ target: Self) -> Bool {
        (extraTracking || !target.extraTracking) && (fingerprinting || !target.fingerprinting)
            && (hardened || !target.hardened)
    }
}

/// The ordinary browsing default, shared across the app's ordinary spaces only.
@Observable final class TrackingDefault {
    /// Whether Plume adds WebKit's baseline tracking flag to ordinary HTTPS navigations.
    var enabled: Bool {
        didSet { if enabled != oldValue { revision += 1 } }
    }

    /// Changing the default invalidates previously suspended documents.
    private(set) var revision = 0

    /// Creates the ordinary tracking preference without reading site information.
    /// - Parameter enabled: Whether the user opted in.
    init(enabled: Bool = false) { self.enabled = enabled }
}

/// Session-only choices isolated by space or private window.
@Observable final class ProtectionPolicy {
    // A change to one switch must not freeze the defaults for the others.
    private struct Choices {
        var extraTracking: Bool?
        var fingerprinting: Bool?
        var hardened: Bool?
    }

    private var values: [String: Choices] = [:]
    private var hardening: Hardening?
    private var ordinaryDefault: TrackingDefault?
    private var initialRevision = 0
    private var changed: Set<String> = []

    /// Connects a new ordinary profile to the local app setting before opening documents.
    /// - Parameter preference: The shared ordinary default. Private and isolated stores do not receive it.
    func useOrdinaryDefault(_ preference: TrackingDefault) {
        guard ordinaryDefault == nil else { return }
        ordinaryDefault = preference
        initialRevision = revision
    }

    /// Connects the store before its first navigation without copying a site decision.
    /// - Parameter defaults: The global choice and the choice for this scope.
    func useHardening(_ defaults: Hardening) {
        guard hardening == nil else { return }
        hardening = defaults
        initialRevision = revision
    }

    /// The generation of all defaults that this store observes.
    var revision: Int { (ordinaryDefault?.revision ?? 0) + (hardening?.revision ?? 0) }

    /// Whether a cached item needs explicit evidence of the current generation.
    var requiresHistoryRevision: Bool { revision != initialRevision }

    private var standard: DocumentProtection {
        DocumentProtection(extraTracking: ordinaryDefault?.enabled ?? true, hardened: hardening?.enabled ?? false)
    }

    /// Returns the protections requested for a normalized site.
    ///
    /// - Parameter site: The HTTPS authority.
    /// - Returns: The site's choice or the default in its store.
    func rules(_ site: String) -> DocumentProtection {
        var result = standard
        guard let choice = values[site] else { return result }
        if let tracking = choice.extraTracking { result.extraTracking = tracking }
        if let fingerprinting = choice.fingerprinting { result.fingerprinting = fingerprinting }
        if let hardened = choice.hardened { result.hardened = hardened }
        return result
    }

    /// Resolves a document policy without transferring a form exception to an insecure or isolated page.
    ///
    /// - Parameters:
    ///   - address: The validated document destination.
    ///   - isolated: Whether the view is a preview or an authentication session.
    /// - Returns: The site's choices with extra tracking protection enforced outside regular HTTPS browsing.
    func document(_ address: WebAddress, isolated: Bool) -> DocumentProtection {
        var result = rules(DeviceRequest.authority(address))
        if isolated || address.url.scheme?.lowercased() != "https" { result.extraTracking = true }
        return result
    }

    /// Updates future main-frame navigations to the site.
    ///
    /// - Parameters:
    ///   - site: The exact trusted authority.
    ///   - value: The settings selected by the user.
    func set(_ site: String, to value: DocumentProtection) {
        let old = rules(site)
        guard old != value else { return }
        var choice = values[site] ?? Choices()
        if old.hardened != value.hardened { choice.hardened = value.hardened }
        if old.extraTracking != value.extraTracking { choice.extraTracking = value.extraTracking }
        if old.fingerprinting != value.fingerprinting { choice.fingerprinting = value.fingerprinting }
        changed.insert(site)
        values[site] = choice
    }

    /// Returns a site to the default protections.
    ///
    /// - Parameter site: The exact trusted authority.
    func reset(_ site: String) {
        guard values.removeValue(forKey: site) != nil else { return }
        changed.insert(site)
    }

    /// Checks if a suspended document can still use the original policy.
    ///
    /// - Parameters:
    ///   - site: The destination's authority.
    ///   - observedRevision: The verified generation of this specific cached document, if known.
    /// - Returns: False for a changed site or a document without evidence of the current defaults.
    func canResume(_ site: String, observedRevision: Int? = nil) -> Bool {
        !changed.contains(site) && rules(site) == standard
            && (observedRevision ?? initialRevision) == revision
    }

    /// Removes temporary preferences without trusting older cached documents.
    func clear() { values.removeAll() }
}
