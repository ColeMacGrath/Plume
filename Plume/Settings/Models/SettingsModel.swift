import SwiftUI

/// App-wide preferences, independent of sites and spaces.
@Observable final class SettingsModel {
    #if PLUME_STORE
        /// Whether search phrases may go to Google before the person decides.
        ///
        /// The App Store version asks first.
        nonisolated static let suggestsByDefault = false
    #else
        /// Whether search phrases may go to Google before the person decides.
        nonisolated static let suggestsByDefault = true
    #endif

    /// A stable destination in the standard Mac Settings toolbar.
    enum Pane: String, CaseIterable {
        /// Browser, search and archive preferences.
        case general
        /// Ordinary profiles and their colors.
        case spaces
        /// Provider access for one ordinary space.
        case extensions
        /// How to open links received from other apps.
        case links
        /// Local site grants and HTTP exceptions.
        case privacy
        /// Customizable menu bindings.
        case shortcuts
    }

    /// The selected Privacy section for this launch, without a site or space identity.
    var privacySection: PrivacySection = .browser

    /// Opens a specific section in the existing Privacy pane.
    /// - Parameter section: The destination of a Settings shortcut.
    func selectPrivacy(_ section: PrivacySection) {
        privacySection = section
        pane = .privacy
    }

    /// The last pane, shared with direct menu actions.
    ///
    /// Never stores the selected space or site.
    var pane: Pane {
        didSet {
            if oldValue != pane { defaults?.set(pane.rawValue, forKey: "settingsPane") }
        }
    }

    /// A bounded resting size for the Start Page shelf.
    enum ShelfSize: Int, CaseIterable {
        /// A compact 30-point image.
        case small = 50
        /// The original 42-point image.
        case standard = 62
        /// A larger 58-point image.
        case large = 78
    }

    /// Additional target points as the shelf follows the pointer.
    enum ShelfMagnification: Int, CaseIterable {
        /// Keep every icon at rest.
        case off = 0
        /// The original eight-point target growth.
        case standard = 8
        /// A larger 24-point growth.
        case strong = 24
    }

    /// The user's resting shelf size across windows.
    var shelfSize: ShelfSize {
        didSet { defaults?.set(shelfSize.rawValue, forKey: "shelfSize") }
    }

    /// The user's hover magnification across windows.
    var shelfMagnification: ShelfMagnification {
        didSet { defaults?.set(shelfMagnification.rawValue, forKey: "shelfMagnification") }
    }

    /// A validated pair of shelf sizes, including the compact plate padding.
    var shelfTuning: ShelfTuning {
        ShelfTuning(
            rest: Double(shelfSize.rawValue),
            largest: Double(shelfSize.rawValue + shelfMagnification.rawValue),
            margin: ShelfTuning.compact.margin
        )
    }

    #if os(iOS)
        /// Buttons for a finger, or the sidebar of the Mac on an iPad with room for it.
        var layoutStyle: LayoutStyle {
            didSet { defaults?.set(layoutStyle.rawValue, forKey: "layoutStyle") }
        }

        /// Where the address stands on an open iPhone Duo.
        ///
        /// Nil until someone chooses.
        var addressSide: AddressSide? {
            didSet { defaults?.set(addressSide?.rawValue, forKey: "addressSide") }
        }
    #endif

    // The installation key is prepared after Settings itself is created.
    @ObservationIgnored private lazy var allSites = HardeningChoice(
        key: "hardening.all", initial: false, defaults: defaults)

    /// Every private window shares only these defaults, never its website choices.
    @ObservationIgnored private(set) lazy var privateHardening = Hardening(
        all: allSites, scope: HardeningChoice(key: "hardening.private", initial: true, defaults: defaults))

    /// Creates the defaults for a newly opened ordinary registry.
    /// - Parameter id: Its local website data identifier, or nil when storage is unavailable.
    /// - Returns: The shared global choice and a switch owned by the registry.
    func hardening(for id: UUID?) -> Hardening {
        guard let id else {
            return Hardening(all: allSites, scope: HardeningChoice(key: "temporary", initial: true, defaults: nil))
        }
        return Hardening(
            all: allSites,
            scope: HardeningChoice(key: "hardening." + id.uuidString, initial: false, defaults: defaults))
    }

    /// Removes the sealed choice when the directory deletes the space and its receipts.
    /// - Parameter id: The retired local space.
    func forgetHardening(for id: UUID) {
        ProtectedPreference.clear("hardening." + id.uuidString, in: defaults)
    }

    /// The single live ordinary tracking default, passed to ordinary profile registries.
    let trackingDefault: TrackingDefault

    /// Whether ordinary HTTPS pages request Plume’s additional tracking restrictions by default.
    var ordinaryExtraTracking: Bool {
        get { trackingDefault.enabled }
        set {
            trackingDefault.enabled = newValue
            defaults?.set(newValue, forKey: "ordinaryExtraTracking")
        }
    }

    private let defaults: UserDefaults?
    private let key = "alternateMenuKeys"
    private var alternatives: Set<Shortcut>

    /// Creates preferences, keeping Debug and previews entirely in memory.
    ///
    /// - Parameter defaults: Optional preference storage for the installed browser.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        trackingDefault = TrackingDefault(enabled: defaults?.object(forKey: "ordinaryExtraTracking") as? Bool ?? false)
        pane = defaults?.string(forKey: "settingsPane").flatMap(Pane.init(rawValue:)) ?? .general
        alternatives = Set((defaults?.stringArray(forKey: key) ?? []).compactMap(Shortcut.init(rawValue:)))
        shelfSize = (defaults?.object(forKey: "shelfSize") as? Int).flatMap(ShelfSize.init(rawValue:)) ?? .standard
        #if os(iOS)
            layoutStyle = defaults?.string(forKey: "layoutStyle").flatMap(LayoutStyle.init(rawValue:)) ?? .touch
            addressSide = defaults?.string(forKey: "addressSide").flatMap(AddressSide.init(rawValue:))
        #endif
        shelfMagnification =
            (defaults?.object(forKey: "shelfMagnification") as? Int).flatMap(ShelfMagnification.init(rawValue:))
            ?? .standard
    }

    /// Whether any command differs from its standard assignment.
    var customized: Bool { !alternatives.isEmpty }

    /// Whether the given command uses its alternative key equivalent.
    subscript(command: Shortcut) -> Bool {
        get { alternatives.contains(command) }
        set {
            if newValue { alternatives.insert(command) } else { alternatives.remove(command) }
            defaults?.set(alternatives.map(\.rawValue).sorted(), forKey: key)
        }
    }

    /// Returns the key equivalent currently shown in the menu.
    ///
    /// - Parameter command: The operation receiving keyboard input.
    /// - Returns: One of two reserved bindings for that operation.
    func keys(_ command: Shortcut) -> KeyboardShortcut { command.binding(self[command]).keys }

    /// Restores all keyboard shortcuts without changing other settings.
    func reset() {
        alternatives.removeAll()
        defaults?.removeObject(forKey: key)
    }
}
