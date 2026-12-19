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
        var requested: PrivateWebKit.NetworkConnectionIntegrityPolicy = .plumeDefault
        if !extraTracking { requested.remove(.baselineProtections) }
        if !fingerprinting { requested.remove(.fingerprintingProtections) }
        if !extraTracking || !fingerprinting, let original = bridge.networkConnectionIntegrityPolicy(on: preferences) {
            requested.formUnion(original)
        }
        return bridge.setNetworkConnectionIntegrityPolicy(requested, on: preferences)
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

/// Session-only choices isolated by space or private window.
@Observable final class ProtectionPolicy {
    private var values: [String: DocumentProtection] = [:]
    private var changed: Set<String> = []

    /// Returns the protections requested for a normalized site.
    ///
    /// - Parameter site: The HTTPS authority.
    /// - Returns: The site's choice or the protected default.
    func rules(_ site: String) -> DocumentProtection { values[site] ?? DocumentProtection() }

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
        guard rules(site) != value else { return }
        changed.insert(site)
        values[site] = value
    }

    /// Checks if a suspended document can still use the original policy.
    ///
    /// - Parameter site: The destination's authority.
    /// - Returns: False for any site changed in this session.
    func canResume(_ site: String) -> Bool { !changed.contains(site) && rules(site) == DocumentProtection() }

    /// Removes temporary preferences without trusting older cached documents.
    func clear() { values.removeAll() }
}
