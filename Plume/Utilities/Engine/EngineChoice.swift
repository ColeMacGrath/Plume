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

/// A site that opens in a chosen engine, together with its subdomains.
nonisolated struct EngineRule: Identifiable, Equatable, Sendable {
    /// The normalized HTTPS authority the rule names, such as `example.com` or `example.com:8443`.
    let site: String
    /// The engine its pages open in.
    let engine: EngineKind
    /// The site, which is unique within one space.
    var id: String { site }
}

/// One space's default engine and its per-site exceptions.
///
/// The authenticated table and default are bound to an ordinary space. A rule for a domain also covers its
/// subdomains, and the most specific rule wins. A rule with an explicit port, or for an IP address, covers only
/// that exact authority.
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

    /// Sites whose offer to try protected playback in WebKit was declined, kept in memory only.
    private(set) var declinedPlayback: Set<String> = []

    /// Whether the Chromium runtime is installed and intact enough to offer.
    let available: Bool
    private let space: UUID
    private let defaults: UserDefaults?
    @ObservationIgnored private var named: [String: EngineKind]?
    @ObservationIgnored private var digests: [String: EngineKind]?
    @ObservationIgnored private var sorted: [EngineRule]?
    /// Changes with every site rule so views can refresh.
    private(set) var revision = 0
    private var standardKey: String { "engine." + space.uuidString }
    private var rulesKey: String { "engineRules." + space.uuidString }
    /// Earlier releases stored exact-site rules as digests, which cannot be listed.
    private var digestsKey: String { "siteEngine." + space.uuidString }

    /// The most site rules one space lists. 256 of the longest possible names still fit one sealed preference.
    static let limit = 256
    /// The most unlisted rules an earlier release could keep.
    private static let digestLimit = 1024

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
            if self.defaults?.object(forKey: digestsKey) != nil {
                ProtectedPreference.write(loadDigests(), key: digestsKey, in: self.defaults)
            }
        }
    }

    /// Normalizes typed or pasted text into the site a rule names.
    ///
    /// Accepts a host such as `example.com`, a leading `*.`, or a whole web address, whose path is ignored.
    /// HTTP addresses name the same HTTPS site, as Plume upgrades them. The standard port is dropped. A name
    /// without a dot is refused unless it is `localhost`, so a typo such as `https//example.com` can't become a
    /// rule for a host called `https`. Page → Engine for This Site can still name such a host.
    ///
    /// - Parameter input: Untrusted text from Settings or a test.
    /// - Returns: The ASCII lowercase authority, or nil for credentials, other schemes or a malformed host.
    static func site(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 512, !text.contains(where: \.isWhitespace) else { return nil }
        if text.hasPrefix("*.") { text.removeFirst(2) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let site = authority(url) else { return nil }
        let host = url.host(percentEncoded: true) ?? ""
        guard host.contains(".") || host.contains(":") || host.lowercased() == "localhost" else { return nil }
        // A rule covers every subdomain. A suffix such as co.uk would cover sites that have nothing in common.
        // The system makes an exception for some names below a suffix, such as www, so ask about one nobody uses.
        if let name = URL(string: "https://" + site)?.host(), name.contains("."), !name.contains(":"),
            name.contains(where: \.isLetter), !PasskeyRequest.registrable(name, "plume-rule." + name)
        {
            return nil
        }
        return site
    }

    /// The normalized authority of a web address, as rules and page sites name it.
    private static func authority(_ url: URL) -> String? {
        WebAddress.submitted(url, clean: false).map(DeviceRequest.authority)
    }

    /// Whether text is already a normalized authority that a rule may name.
    private static func isSite(_ site: String) -> Bool {
        site.utf8.count <= 300 && !site.contains("/") && !site.contains("@")
            && URL(string: "https://" + site).flatMap(authority) == site
    }

    private func key(_ site: String) -> String {
        Data(SHA256.hash(data: Data((space.uuidString + "|engine|" + site).utf8))).base64EncodedString()
    }

    private func loadNamed() -> [String: EngineKind] {
        if let named { return named }
        var loaded: [String: EngineKind] = [:]
        if let decoded: [String: EngineKind] = ProtectedPreference.read(rulesKey, in: defaults),
            decoded.count <= Self.limit
        {
            let current = Dictionary(
                decoded.map { (WebAddress.current($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
            if current.keys.allSatisfy(Self.isSite) { loaded = current }
        }
        named = loaded
        return loaded
    }

    private func loadDigests() -> [String: EngineKind] {
        if let digests { return digests }
        var loaded: [String: EngineKind] = [:]
        if let decoded: [String: EngineKind] = ProtectedPreference.read(digestsKey, in: defaults),
            decoded.count <= Self.digestLimit,
            decoded.keys.allSatisfy({ Data(base64Encoded: $0)?.count == 32 })
        {
            loaded = decoded
        }
        digests = loaded
        return loaded
    }

    private func save(named values: [String: EngineKind]) {
        named = values
        sorted = nil
        revision &+= 1
        if values.isEmpty {
            ProtectedPreference.clear(rulesKey, in: defaults)
        } else {
            ProtectedPreference.write(values, key: rulesKey, in: defaults)
        }
    }

    private func save(digests values: [String: EngineKind]) {
        digests = values
        revision &+= 1
        if values.isEmpty {
            ProtectedPreference.clear(digestsKey, in: defaults)
        } else {
            ProtectedPreference.write(values, key: digestsKey, in: defaults)
        }
    }

    /// Whether a rule for this site also covers its subdomains: true for domain names without a port.
    private static func covers(subdomainsOf site: String) -> Bool {
        guard !site.contains(":"), !site.hasPrefix("["), let last = site.split(separator: ".").last else {
            return false
        }
        return !last.allSatisfy(\.isNumber)
    }

    /// The rule that decides a site: its own, then the nearest parent domain's.
    ///
    /// - Parameter site: A normalized HTTPS authority.
    /// - Returns: The deciding rule, or nil when the site follows the space default.
    func match(for site: String) -> EngineRule? {
        if let engine = rule(for: site) { return EngineRule(site: site, engine: engine) }
        return inherited(for: site)
    }

    /// The nearest parent domain's rule, ignoring the site's own.
    ///
    /// - Parameter site: A normalized HTTPS authority.
    /// - Returns: The rule that applies once the site's own rule is removed, or nil.
    func inherited(for site: String) -> EngineRule? {
        _ = revision
        guard Self.covers(subdomainsOf: site) else { return nil }
        let named = loadNamed()
        var rest = Substring(site)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if let engine = named[String(rest)] { return EngineRule(site: String(rest), engine: engine) }
        }
        return nil
    }

    /// The engine for a destination: the most specific site rule, then the space default.
    ///
    /// Moves an earlier unlisted rule for this exact site into the listed rules, so Settings can show it.
    ///
    /// - Parameter address: The page to open, or nil for Plume's built-in article.
    /// - Returns: WebKit whenever Chromium is unavailable or the page is not HTTPS.
    func engine(for address: WebAddress?) -> EngineKind {
        guard available else { return .webKit }
        guard let address, address.url.scheme?.lowercased() == "https" else {
            return .webKit
        }
        let site = DeviceRequest.authority(address)
        adopt(site)
        return match(for: site)?.engine ?? standard
    }

    private func adopt(_ site: String) {
        var old = loadDigests()
        var values = loadNamed()
        guard !old.isEmpty, let engine = old.removeValue(forKey: key(site)) else { return }
        if values[site] == nil {
            guard values.count < Self.limit else { return }
            values[site] = engine
            save(named: values)
        }
        save(digests: old)
    }

    /// The listed rules, grouped by domain so a site sits next to its subdomains.
    var rules: [EngineRule] {
        _ = revision
        if let sorted { return sorted }
        let result = loadNamed().map(EngineRule.init).sorted { first, second in
            let a = first.site.split(separator: ".").reversed().joined(separator: ".")
            let b = second.site.split(separator: ".").reversed().joined(separator: ".")
            return a == b ? first.site < second.site : a < b
        }
        sorted = result
        return result
    }

    /// How many rules from earlier releases cannot be listed until their site is opened again.
    var unlisted: Int {
        _ = revision
        return loadDigests().count
    }

    /// Whether another site can get a rule of its own.
    var hasRoom: Bool { rules.count < Self.limit }

    /// Removes the earlier rules that cannot be listed.
    ///
    /// Listed rules stay.
    func forgetUnlisted() {
        guard !loadDigests().isEmpty else { return }
        save(digests: [:])
    }

    /// The site's own rule, ignoring parent domains.
    ///
    /// - Parameter site: A normalized HTTPS authority.
    /// - Returns: The site's engine, or nil when it has no rule of its own.
    func rule(for site: String) -> EngineKind? {
        _ = revision
        return loadNamed()[site] ?? loadDigests()[key(site)]
    }

    /// Sets or clears one site's engine.
    ///
    /// A rule equal to the space default is still kept, so the site stays put if the default later changes.
    /// Clearing removes only this site's own rule, so a parent domain's rule may then apply.
    ///
    /// - Parameters:
    ///   - engine: The engine to remember, or nil to remove the site's own rule.
    ///   - site: A normalized HTTPS authority, as ``site(from:)`` or a page's verified site gives it.
    /// - Returns: False for a malformed site, for Chromium when it is unavailable, or when the list is full.
    @discardableResult func set(_ engine: EngineKind?, for site: String) -> Bool {
        guard available || engine == nil, Self.isSite(site) else { return false }
        var values = loadNamed()
        if let engine {
            guard values[site] != nil || values.count < Self.limit else { return false }
            values[site] = engine
        } else {
            values[site] = nil
        }
        var old = loadDigests()
        if old.removeValue(forKey: key(site)) != nil { save(digests: old) }
        save(named: values)
        return true
    }

    /// Stops offering WebKit for protected playback on a site until Plume quits.
    ///
    /// - Parameter site: The verified site the person declined.
    func declinePlayback(on site: String) { declinedPlayback.insert(site) }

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
        if await ChromiumEngine.shared.erase(space: space.uuidString) {
            resetPending = false
            defaults?.removeObject(forKey: key)
        } else {
            ChromiumEngine.shared.releaseIfUnused()
        }
    }

    /// Clears every rule when the space is deleted.
    func clear() {
        named = [:]
        digests = [:]
        declinedPlayback = []
        sorted = nil
        revision &+= 1
        ProtectedPreference.clear(rulesKey, in: defaults)
        ProtectedPreference.clear(digestsKey, in: defaults)
        ProtectedPreference.clear(standardKey, in: defaults)
        for prefix in ["chromium.temporary.", "chromium.cookies.", "chromium.reset."] {
            ProtectedPreference.clear(prefix + space.uuidString, in: defaults)
        }
    }
}
