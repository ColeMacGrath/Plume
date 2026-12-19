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
/// Sites are stored as salted digests, like ``SiteZoom``, so the preference file never lists visited sites.
@Observable final class EngineChoice {
    /// The engine for sites without their own rule.
    var standard: EngineKind {
        didSet {
            guard oldValue != standard else { return }
            if let defaults { defaults.set(standard.rawValue, forKey: standardKey) }
        }
    }
    /// Whether the Chromium runtime is installed and intact enough to offer.
    let available: Bool
    private let space: UUID
    private let defaults: UserDefaults?
    @ObservationIgnored private var sites: [String: EngineKind]?
    /// Changes with every site rule so views can refresh.
    private(set) var revision = 0
    private var standardKey: String { "engine." + space.uuidString }
    private var sitesKey: String { "siteEngine." + space.uuidString }

    /// The most site rules one space keeps before dropping the oldest digest.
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
        self.available = available
        let saved = self.defaults?.string(forKey: "engine." + self.space.uuidString).flatMap(EngineKind.init)
        standard = available ? saved ?? .webKit : .webKit
    }

    private func key(_ site: String) -> String {
        Data(SHA256.hash(data: Data((space.uuidString + "|engine|" + site).utf8))).base64EncodedString()
    }

    private func load() -> [String: EngineKind] {
        if let sites { return sites }
        var loaded: [String: EngineKind] = [:]
        if let data = defaults?.data(forKey: sitesKey), data.count <= 131_072,
            let decoded = try? JSONDecoder().decode([String: EngineKind].self, from: data),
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
            return address == nil ? .webKit : standard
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
        guard let defaults else { return }
        if values.isEmpty {
            defaults.removeObject(forKey: sitesKey)
        } else if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: sitesKey)
        }
    }

    /// Clears every rule when the space is deleted.
    func clear() {
        sites = [:]
        revision &+= 1
        defaults?.removeObject(forKey: sitesKey)
        defaults?.removeObject(forKey: standardKey)
    }
}
