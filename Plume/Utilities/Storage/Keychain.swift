import Foundation
import Security
import Synchronization

/// One group of small secrets that Plume keeps outside its own files.
nonisolated protocol KeychainItems: Sendable {
    /// Reads one item.
    ///
    /// - Parameter account: Its name inside the group.
    /// - Returns: Its bytes, or nil when there is none.
    /// - Throws: An error when the group can’t be read now, for example while the Mac is locked.
    func read(_ account: String) throws -> Data?

    /// Adds or replaces one item.
    ///
    /// - Parameters:
    ///   - data: Its bytes.
    ///   - account: Its name inside the group.
    /// - Throws: An error when nothing changed.
    func write(_ data: Data, for account: String) throws

    /// Deletes one item, or does nothing when there is none.
    ///
    /// - Parameter account: Its name inside the group.
    /// - Throws: An error when the item is still there.
    func remove(_ account: String) throws

    /// Lists the names in the group.
    ///
    /// - Returns: Every name, in no particular order.
    /// - Throws: An error when the group can’t be read now.
    func accounts() throws -> [String]
}

/// A group of items in one of the two keychains of this Mac.
nonisolated struct MacKeychain: KeychainItems {
    /// The group’s name.
    let service: String
    /// Whether macOS ties the items to Plume’s signature and to an unlocked Mac.
    ///
    /// Otherwise they are in the login keychain, the only one for an app without a provisioning profile.
    let guarded: Bool

    #if os(macOS)
        /// Whether this copy of Plume has a provisioned identifier, which the keychain tied to a signature needs.
        static let belongsToSignature: Bool = {
            #if DEBUG
                return false
            #else
                guard let task = SecTaskCreateFromSelf(nil), let bundle = Bundle.main.bundleIdentifier,
                    let id = SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil)
                        as? String,
                    let team = SecTaskCopyValueForEntitlement(
                        task, "com.apple.developer.team-identifier" as CFString, nil) as? String
                else { return false }
                return id == team + "." + bundle
            #endif
        }()
    #endif

    /// Describes the items of this group in this one keychain.
    ///
    /// - Parameter account: One item’s name, or nil for the whole group.
    /// - Returns: The fields that every request to macOS starts with.
    func query(_ account: String? = nil) -> [String: Any] {
        var fields: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
            // Always name one keychain. Without this key, macOS 27.3 also deletes the match in the other one.
            kSecUseDataProtectionKeychain as String: guarded,
        ]
        if let account { fields[kSecAttrAccount as String] = account }
        return fields
    }

    func read(_ account: String) throws -> Data? {
        var fields = query(account)
        fields[kSecReturnData as String] = true
        var result: CFTypeRef?
        // Security writes a retained result only into this local variable during the synchronous call.
        let status = unsafe SecItemCopyMatching(fields as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw LocalStorage.Failure.keyUnavailable }
        return data
    }

    func write(_ data: Data, for account: String) throws {
        var values: [String: Any] = [kSecValueData as String: data]
        // Only the guarded keychain knows this rule.
        if guarded { values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly }
        var status = SecItemUpdate(query(account) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw LocalStorage.Failure.keyUnavailable }
    }

    func remove(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LocalStorage.Failure.keyUnavailable }
    }

    func accounts() throws -> [String] {
        var fields = query()
        fields[kSecReturnAttributes as String] = true
        fields[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = unsafe SecItemCopyMatching(fields as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw LocalStorage.Failure.keyUnavailable
        }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }
}

/// Keeps one group of secrets in the best keychain this copy of Plume may use.
///
/// Earlier versions used the login keychain, where any program of the same person can replace or delete an item. A
/// signed release moves each group once to the keychain that belongs to Plume’s signature. The earlier copy stays until
/// a later launch has read the new one, so an interrupted move loses nothing.
nonisolated struct Keychain: KeychainItems {
    private enum Place { case earlier, current }

    /// What this process settled on for each group.
    ///
    /// Everyone asks before the first read or write.
    private static let places = Mutex<[String: Place]>([:])
    /// Records the move inside the new group, where only Plume can write.
    private static let mark = "Plume.moved"
    private static let copied = Data([1])
    private static let finished = Data([2])

    private let name: String
    private let earlier: any KeychainItems
    private let current: (any KeychainItems)?
    private let permanent: Bool
    private let moves: Bool

    /// Describes a group without opening it.
    ///
    /// - Parameters:
    ///   - service: The group’s name.
    ///   - permanent: Whether losing an item would make other data unreadable, so an earlier copy goes only once the
    ///     new one holds the same bytes.
    init(service: String, permanent: Bool = false) {
        #if os(macOS)
            self.init(
                name: service, earlier: MacKeychain(service: service, guarded: false),
                current: MacKeychain.belongsToSignature ? MacKeychain(service: service, guarded: true) : nil,
                permanent: permanent,
                // An assistant process can run beside the browser. Only one of them may move anything.
                moves: !CommandLine.arguments.contains("--mcp"))
        #else
            // iPhone and iPad have only the keychain that belongs to the signature, so nothing ever moves.
            self.init(name: service, earlier: MacKeychain(service: service, guarded: true), current: nil, moves: false)
        #endif
    }

    /// Describes a group in two given places.
    ///
    /// - Parameters:
    ///   - name: Identifies the group in this process.
    ///   - earlier: Where earlier versions kept it.
    ///   - current: Where it belongs, or nil when this copy of Plume can’t use that place.
    ///   - permanent: Whether losing an item would make other data unreadable.
    ///   - moves: Whether this process may move the group.
    init(
        name: String, earlier: any KeychainItems, current: (any KeychainItems)?, permanent: Bool = false,
        moves: Bool = true
    ) {
        self.name = name
        self.earlier = earlier
        self.current = current
        self.permanent = permanent
        self.moves = moves
    }

    func read(_ account: String) throws -> Data? { try items().read(account) }

    func write(_ data: Data, for account: String) throws { try items().write(data, for: account) }

    func remove(_ account: String) throws { try items().remove(account) }

    func accounts() throws -> [String] { try items().accounts().filter { $0 != Self.mark } }

    /// Forgets which place this process uses, as a new launch does.
    ///
    /// - Parameter name: The group.
    static func relaunch(_ name: String) { places.withLock { $0[name] = nil } }

    private func items() throws -> any KeychainItems {
        guard let current else { return earlier }
        // Only one thread moves a group, and the others wait for it.
        let place = try Self.places.withLock { places in
            if let place = places[name] { return place }
            // An error here isn’t an answer. The earlier copy could be old, so nothing is read from it.
            let place: Place
            if let state = try current.read(Self.mark) {
                if state == Self.copied, moves { retire(current) }
                place = .current
            } else {
                place = moves && move(to: current) ? .current : .earlier
            }
            places[name] = place
            return place
        }
        return place == .current ? current : earlier
    }

    /// Copies the whole group and checks every copy before the mark makes it count.
    ///
    /// A key that data depends on is never deleted or replaced here, even if the mark was lost after an earlier move.
    private func move(to current: any KeychainItems) -> Bool {
        do {
            // An interrupted move can have left copies of items that were deleted since.
            if !permanent { for account in try current.accounts() { try current.remove(account) } }
            for account in try earlier.accounts() {
                guard let data = try earlier.read(account) else { continue }
                if permanent, let kept = try current.read(account), kept != data { return false }
                try current.write(data, for: account)
                guard try current.read(account) == data else { return false }
            }
            try current.write(Self.copied, for: Self.mark)
            return true
        } catch {
            // Nothing counts without the mark. The next launch starts over from the earlier copy.
            return false
        }
    }

    /// Deletes the earlier copy, one launch after the move.
    ///
    /// Only the new place ever holds the mark. Seeing it in the earlier one means that both names reach the same items,
    /// so nothing is deleted. A key that data depends on is also read again after each deletion and put back if it went
    /// too.
    private func retire(_ current: any KeychainItems) {
        do {
            let accounts = try earlier.accounts()
            guard !accounts.contains(Self.mark), try earlier.read(Self.mark) == nil else { return }
            for account in accounts {
                guard permanent else {
                    try earlier.remove(account)
                    continue
                }
                guard let data = try earlier.read(account), try current.read(account) == data else { return }
                try earlier.remove(account)
                guard try current.read(account) == data else {
                    try current.write(data, for: account)
                    return
                }
            }
            try current.write(Self.finished, for: Self.mark)
        } catch {
            // Plume no longer reads the earlier copy. The next launch tries to delete it again.
        }
    }
}
