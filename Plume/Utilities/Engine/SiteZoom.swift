import CryptoKit
import Foundation

/// Bounded page scale preferences belonging to one website data store.
final class SiteZoom {
    /// Supported layout percentages in keyboard order.
    static let levels = [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]
    private let space: UUID
    private let defaults: UserDefaults?
    private var values: [String: Int]?
    private var name: String { "siteZoom." + space.uuidString }

    /// Creates a lazy scale table for an ordinary or disposable profile.
    ///
    /// - Parameters:
    ///   - space: The ordinary profile, absent for memory-only storage.
    ///   - defaults: Preference destination, absent for ephemeral sessions.
    init(space: UUID? = nil, defaults: UserDefaults? = nil) {
        self.space = space ?? UUID()
        self.defaults = space == nil ? nil : defaults
    }

    private func key(_ site: String) -> String {
        Data(SHA256.hash(data: Data((space.uuidString + "|zoom|" + site).utf8))).base64EncodedString()
    }

    private func load() {
        guard values == nil else { return }
        values = [:]
        let saved: [String: Int]? = ProtectedPreference.read(name, in: defaults)
        let legacy = defaults?.object(forKey: "protected." + name) == nil ? defaults?.data(forKey: name) : nil
        let previous = legacy.flatMap { data in
            data.count <= 65536 ? try? JSONDecoder().decode([String: Int].self, from: data) : nil
        }
        guard let decoded = saved ?? previous,
            decoded.count <= 1024,
            decoded.allSatisfy({
                Data(base64Encoded: $0.key)?.count == 32 && Self.levels.contains($0.value)
            })
        else { return }
        values = decoded
        if previous != nil { ProtectedPreference.write(decoded, key: name, in: defaults) }
    }

    /// Reads the explicit preference for an HTTPS authority.
    ///
    /// - Parameter site: A validated authority, or nil for an offline page.
    /// - Returns: The layout percentage, defaulting to 100.
    func percent(for site: String?) -> Int {
        guard let site else { return 100 }
        load()
        guard let values, !values.isEmpty else { return 100 }
        return values[key(site)] ?? 100
    }

    /// Remembers only explicit changes and drops a site when reset.
    ///
    /// - Parameters:
    ///   - percent: One supported layout percentage.
    ///   - site: The committed authority.
    /// - Returns: False when the earlier percentage is still saved.
    @discardableResult func set(_ percent: Int, for site: String) -> Bool {
        guard Self.levels.contains(percent) else { return false }
        load()
        let digest = key(site)
        if percent == 100 {
            values?[digest] = nil
        } else {
            if let saved = values, saved.count >= 1024, saved[digest] == nil, let first = saved.keys.min() {
                values?[first] = nil
            }
            values?[digest] = percent
        }
        guard let values else { return false }
        return ProtectedPreference.write(values, key: name, in: defaults)
    }

    /// Clears all page preferences when the profile is retired.
    func clear() {
        values = [:]
        ProtectedPreference.clear(name, in: defaults)
    }
}
