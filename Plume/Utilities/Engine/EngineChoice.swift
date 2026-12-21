import CryptoKit
import Foundation
import Observation

/// The browser engine that draws a page.
nonisolated enum EngineKind: String, CaseIterable, Codable, Sendable {
    /// Apple's WebKit, inside Plume's own process boundary.
    case webKit
    /// Chromium, in Plume's separate engine process with its own extensions.
    case chromium

    /// The name shown in menus and Settings.
    var title: LocalizedStringResource {
        switch self {
        case .webKit: "WebKit"
        case .chromium: "Chromium"
        }
    }

    /// The other engine, for the swap command.
    var other: Self { self == .webKit ? .chromium : .webKit }
}

/// One space's default engine and its per-site exceptions.
///
/// The authenticated table and default are bound to an ordinary space.
@Observable final class EngineChoice {
    /// The engine for sites without their own rule.
    var standard: EngineKind {
        didSet {
            guard oldValue != standard else { return }
            ProtectedPreference.write(standard, key: standardKey, in: defaults)
        }
    }
    /// Direct newly opened ordinary tabs to a separate in-memory context.
    var temporary: Bool {
        didSet { ProtectedPreference.write(temporary, key: "chromium.temporary." + space.uuidString, in: defaults) }
    }
    /// Block third-party cookie traffic in newly opened ordinary Chromium pages.
    var blockThirdParty: Bool {
        didSet { ProtectedPreference.write(blockThirdParty, key: "chromium.cookies." + space.uuidString, in: defaults) }
    }
    /// The current in-memory context, separate from private windows and saved data.
    let memoryID = UUID().uuidString
    /// Whether deletion of the saved profile still needs an engine acknowledgement.
    private(set) var resetPending: Bool
    /// Prevent duplicate requests for the same profile.
    private(set) var resetting = false

    /// Whether the Chromium runtime is installed and intact enough to offer.
    let available: Bool
    private let space: UUID
    private let defaults: UserDefaults?
    @ObservationIgnored private var sites: [String: EngineKind]?
    /// Changes with every site rule so views can refresh.
    private(set) var revision = 0
    private var standardKey: String { "engine." + space.uuidString }
    private var sitesKey: String { "siteEngine." + space.uuidString }

    /// The most site rules one space keeps before dropping the lexicographically first digest.
    static let limit = 1024

    /// Creates the choice for an ordinary or memory-only space.
    ///
    /// - Parameters:
    ///   - space: The ordinary profile, absent for a private session.
    ///   - defaults: Preference storage, absent for memory only.
    ///   - available: Whether Chromium can be offered.
    init(space: UUID? = nil, defaults: UserDefaults? = nil, available: Bool = ChromiumEngine.installed) {
        self.space = space ?? UUID()
        self.defaults = space == nil ? nil : defaults
        func restrictiveOption(_ name: String) -> Bool {
            guard let space else { return true }
            let key = "chromium." + name + "." + space.uuidString
            let saved: Bool? = ProtectedPreference.read(key, in: defaults)
            return saved ?? (defaults?.object(forKey: "protected." + key) != nil)
        }
        temporary = restrictiveOption("temporary")
        blockThirdParty = restrictiveOption("cookies")
        resetPending = space.map { defaults?.bool(forKey: "chromium.reset." + $0.uuidString) ?? false } ?? false
        self.available = available
        let saved: EngineKind? = ProtectedPreference.read("engine." + self.space.uuidString, in: self.defaults)
        standard = available ? saved ?? .webKit : .webKit
        // An unauthenticated legacy choice must never opt a page into a different engine.
        if ProtectedPreference.cipher != nil {
            if self.defaults?.object(forKey: standardKey) != nil {
                ProtectedPreference.write(standard, key: standardKey, in: self.defaults)
            }
            if self.defaults?.object(forKey: sitesKey) != nil {
                ProtectedPreference.write(load(), key: sitesKey, in: self.defaults)
            }
        }
    }

    private func key(_ site: String) -> String {
        Data(SHA256.hash(data: Data((space.uuidString + "|engine|" + site).utf8))).base64EncodedString()
    }

    private func load() -> [String: EngineKind] {
        if let sites { return sites }
        var loaded: [String: EngineKind] = [:]
        if let decoded: [String: EngineKind] = ProtectedPreference.read(sitesKey, in: defaults),
            decoded.count <= Self.limit,
            decoded.keys.allSatisfy({ Data(base64Encoded: $0)?.count == 32 })
        {
            loaded = decoded
        }
        sites = loaded
        return loaded
    }

    /// The engine for a destination: the site's own rule, then the space default.
    ///
    /// - Parameter address: The page to open, or nil for Plume's built-in article.
    /// - Returns: WebKit whenever Chromium is unavailable or the page is not HTTPS.
    func engine(for address: WebAddress?) -> EngineKind {
        guard available else { return .webKit }
        guard let address, address.url.scheme?.lowercased() == "https" else {
            return .webKit
        }
        return load()[key(DeviceRequest.authority(address))] ?? standard
    }

    /// Whether a site has a rule of its own.
    ///
    /// - Parameter site: A normalized HTTPS authority.
    /// - Returns: The site's engine, or nil when it follows the space.
    func rule(for site: String) -> EngineKind? {
        _ = revision
        return load()[key(site)]
    }

    /// Sets or clears one site's engine.
    ///
    /// A rule equal to the space default is still kept, so the site stays put if the default later changes.
    ///
    /// - Parameters:
    ///   - engine: The engine to remember, or nil to follow the space.
    ///   - site: A normalized HTTPS authority.
    func set(_ engine: EngineKind?, for site: String) {
        guard available || engine == nil else { return }
        var values = load()
        let digest = key(site)
        if let engine {
            if values.count >= Self.limit, values[digest] == nil, let first = values.keys.min() {
                values[first] = nil
            }
            values[digest] = engine
        } else {
            values[digest] = nil
        }
        sites = values
        revision &+= 1
        ProtectedPreference.write(values, key: sitesKey, in: defaults)
    }

    /// Requests removal after explicit confirmation.
    ///
    /// An open profile stays pending until a later check.
    func resetProfile() async {
        guard available, !resetting else { return }
        resetting = true
        defer { resetting = false }
        let key = "chromium.reset." + space.uuidString
        resetPending = true
        defaults?.set(true, forKey: key)
        if await ChromiumEngine.shared.erase(space: space.uuidString, memory: false, host: nil) {
            resetPending = false
            defaults?.removeObject(forKey: key)
        } else {
            ChromiumEngine.shared.releaseIfUnused()
        }
    }

    /// Clears every rule when the space is deleted.
    func clear() {
        sites = [:]
        revision &+= 1
        ProtectedPreference.clear(sitesKey, in: defaults)
        ProtectedPreference.clear(standardKey, in: defaults)
        for prefix in ["chromium.temporary.", "chromium.cookies.", "chromium.reset."] {
            ProtectedPreference.clear(prefix + space.uuidString, in: defaults)
        }
    }
}
