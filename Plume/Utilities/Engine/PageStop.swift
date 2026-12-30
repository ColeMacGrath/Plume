import WebKit

/// What a tab knows about a page whose process ended, kept in memory only.
///
/// It says nothing about why. An ordinary lack of memory and a detected memory fault look the same from here.
struct PageStop {
    /// The document that stopped, or the first one that never arrived.
    ///
    /// Opening it again is always a plain GET.
    var address: WebAddress?
    /// Whether the page stopped again after the person opened it again.
    ///
    /// Then nothing suggests a third try.
    var isRepeated = false
    /// Adds hardened browsing for the site in this space before the page opens again.
    ///
    /// It returns false if the protection didn’t take effect, and then the page stays stopped. It is `nil` when the
    /// page already had that protection or can’t get it.
    var harden: (() -> Bool)?

    /// Whether Plume may load a lost document again without asking.
    ///
    /// Sending a form again is never Plume’s decision.
    ///
    /// - Parameters:
    ///   - request: The request that WebKit is about to repeat.
    ///   - type: Why WebKit repeats it.
    /// - Returns: True for a plain GET.
    static func mayRepeat(_ request: URLRequest, type: WKNavigationType) -> Bool {
        type != .formSubmitted && type != .formResubmitted && TransferPolicy.address(request) != nil
    }

    /// Offers hardened browsing only where it adds something and WebKit can apply it.
    ///
    /// - Parameters:
    ///   - site: The authority of a committed page with a verified connection, or `nil`.
    ///   - policy: The choices of the space or private window that showed the page.
    /// - Returns: The action, or `nil` for a page that is already hardened or can’t be.
    static func hardening(_ site: String?, in policy: ProtectionPolicy?) -> (() -> Bool)? {
        guard #available(macOS 26.4, *), let site, let policy, !policy.rules(site).hardened else { return nil }
        // Lockdown Mode is stricter, and the system already applies it.
        let system = WKWebpagePreferences()
        guard system.securityRestrictionMode == .none, !system.isLockdownModeEnabled else { return nil }
        return { [weak policy] in
            guard let policy else { return false }
            var rules = policy.rules(site)
            rules.hardened = true
            policy.set(site, to: rules)
            return policy.rules(site).hardened
        }
    }
}

/// How a person opens a page again after its process ended.
enum StopChoice {
    /// With the same engine and protection.
    case retry
    /// With hardened browsing for the site in this space.
    case harden
    #if !PLUME_STORE
        /// In WebKit instead of Chromium, where the person may have to sign in again.
        case webKit
    #endif
}
