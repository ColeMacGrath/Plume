// plume-allow: WebKit’s view reports its appearance as UIKit traits on iPhone and iPad.
import Foundation
import CryptoKit
import Observation
import WebKit

/// Adaptive page colors for one browsing space, including a bounded list of exceptions.
@Observable final class SiteColors {
    /// Whether the verified switches worked on the last configuration.
    private(set) var supported = true
    /// Whether to adapt light pages when the system uses dark appearance.
    ///
    /// Off until the person chooses it, because WebKit does more work on light pages while it adapts them.
    private(set) var enabled = false
    private var exceptions: Set<String> = []
    private let defaults: UserDefaults?
    private let prefix: String
    private let pages = NSHashTable<PageColors>.weakObjects()

    /// Creates a memory-only policy unless supplied with an ordinary space and its preferences.
    ///
    /// - Parameters:
    ///   - id: The stable space identity, absent in private windows.
    ///   - defaults: Storage only for ordinary user choices.
    init(id: UUID? = nil, defaults: UserDefaults? = nil) {
        prefix = "pageColors." + (id ?? UUID()).uuidString
        self.defaults = id == nil ? nil : defaults
        enabled = self.defaults?.object(forKey: prefix + ".enabled") as? Bool ?? false
        let stored: [String]? = ProtectedPreference.read(prefix, in: self.defaults)
        let legacy =
            self.defaults?.object(forKey: "protected." + prefix) == nil
            ? self.defaults?.stringArray(forKey: prefix) : nil
        if let saved = stored ?? legacy, saved.count <= 1024,
            saved.allSatisfy({ $0.utf8.count == 44 && Data(base64Encoded: $0)?.count == 32 })
        {
            exceptions = Set(saved)
            if legacy != nil { ProtectedPreference.write(saved, key: prefix, in: self.defaults) }
        }
    }

    private func key(_ site: String) -> String {
        Data(SHA256.hash(data: Data((prefix + "|" + site).utf8))).base64EncodedString()
    }

    /// Checks a site's opt-out independently of the master preference.
    ///
    /// - Parameter site: The exact HTTPS authority.
    /// - Returns: False for sites that keep their original colors.
    func adapts(_ site: String) -> Bool { !exceptions.contains(key(site)) }

    /// Changes the master preference in this store and refreshes attached pages.
    ///
    /// - Parameter on: Whether to adapt eligible websites.
    func setEnabled(_ on: Bool) {
        guard enabled != on else { return }
        enabled = on
        defaults?.set(on, forKey: prefix + ".enabled")
        for page in pages.allObjects { page.refresh() }
    }

    /// Updates a site's preference without reloading its documents.
    ///
    /// - Parameters:
    ///   - site: The selected authority.
    ///   - on: Whether to follow the master switch.
    /// - Returns: False when the earlier choice is still saved.
    @discardableResult func set(_ site: String, adapt on: Bool) -> Bool {
        let digest = key(site)
        if on {
            exceptions.remove(digest)
        } else {
            if exceptions.count >= 1024, let first = exceptions.min() { exceptions.remove(first) }
            exceptions.insert(digest)
        }
        let isSaved = ProtectedPreference.write(Array(exceptions), key: prefix, in: defaults)
        for page in pages.allObjects where page.site == site { page.refresh() }
        return isSaved
    }

    /// Registers a weak reference to one live document.
    ///
    /// - Parameter page: A preference binding that dies with the view.
    func attach(_ page: PageColors) { pages.add(page) }

    /// Hides settings if a runtime switch is missing or incompatible.
    func unavailable() { supported = false }

    /// Removes the preference records when deleting a space.
    func erase() {
        ProtectedPreference.clear(prefix, in: defaults)
        defaults?.removeObject(forKey: prefix + ".enabled")
        exceptions.removeAll()
    }

    /// Computes whether WebKit should adapt the document.
    ///
    /// - Parameters:
    ///   - dark: Whether macOS currently requests dark content.
    ///   - enabled: The space's master choice.
    ///   - eligible: Whether this page follows that choice.
    /// - Returns: True only with all three inputs enabled.
    static func active(dark: Bool, enabled: Bool, eligible: Bool) -> Bool {
        dark && enabled && eligible
    }
}

/// Retains the preferences supplied before the web view was created.
final class PageColors {
    private let settings: SiteColors
    private let preferences: WKPreferences
    private var dark: Bool
    private var last: Bool?
    /// The current top-level site, absent for the built-in article.
    private(set) var site: String?

    /// Prepares the first paint using the app's effective appearance.
    ///
    /// - Parameters:
    ///   - settings: The owning space.
    ///   - preferences: The original view preferences.
    ///   - address: The restored destination, if known.
    init(settings: SiteColors, preferences: WKPreferences, address: WebAddress?) {
        self.settings = settings
        self.preferences = preferences
        site = address.map(DeviceRequest.authority)
        #if os(macOS)
            dark = NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #else
            // The view reports its own appearance as soon as it exists, before anything is drawn.
            dark = false
        #endif
        settings.attach(self)
        refresh()
    }

    /// Updates the selected site on navigation, including after a redirect.
    ///
    /// - Parameter address: The main document's checked address.
    func select(_ address: WebAddress?) {
        site = address.map(DeviceRequest.authority)
        refresh()
    }

    #if os(macOS)
        /// Receives the actual web view's appearance without polling.
        ///
        /// - Parameter appearance: The system's effective appearance for this view.
        func changed(_ appearance: NSAppearance) {
            dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            refresh()
        }
    #else
        /// Receives the actual web view's appearance without polling.
        ///
        /// - Parameter traits: The system's settings for this view.
        func changed(_ traits: UITraitCollection) {
            dark = traits.userInterfaceStyle == .dark
            refresh()
        }
    #endif

    /// Writes the verified switch only when the desired rendering changes.
    func refresh() {
        guard #available(macOS 27.3, *) else { return }
        let desired = SiteColors.active(
            dark: dark, enabled: settings.supported && settings.enabled,
            eligible: site.map(settings.adapts) ?? false)
        guard desired != last else { return }
        if PrivateWebKit.live.setAdaptiveDarkModeEnabled(desired, on: preferences).isApplied {
            last = desired
        } else {
            settings.unavailable()
        }
    }
}
