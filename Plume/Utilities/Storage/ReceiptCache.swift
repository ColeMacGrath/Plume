import Foundation
import Synchronization

/// Remembers receipts that were read ahead, so a choice at launch or in Settings doesn’t wait for the Keychain.
///
/// Until ``warm(where:)`` runs, every read goes to the Keychain. A process that never calls it, such as an assistant
/// beside the browser, always sees the latest change.
nonisolated final class ReceiptCache: KeychainItems {
    private struct State {
        /// What the Keychain holds, or nil until something was read ahead.
        var items: [String: Data]?
        /// Names that changed here, which a slower read ahead must not bring back.
        var changed: Set<String> = []
    }

    private let source: any KeychainItems
    private let state = Mutex(State())
    /// Keeps the order of two changes the same in the Keychain and here.
    private let changes = Mutex(())

    /// Stands in front of a group without opening it.
    ///
    /// - Parameter source: The group.
    init(_ source: any KeychainItems) { self.source = source }

    /// Reads some items ahead.
    ///
    /// Call it away from the main actor.
    ///
    /// An item that can’t be read now is left for its first use, which reports the error.
    ///
    /// - Parameter isNeeded: Whether a name is one of them.
    func warm(where isNeeded: (String) -> Bool) {
        state.withLock { if $0.items == nil { $0.items = [:] } }
        guard let names = try? source.accounts() else { return }
        for name in names where isNeeded(name) {
            guard let data = try? source.read(name) else { continue }
            state.withLock { if !$0.changed.contains(name) { $0.items?[name] = data } }
        }
    }

    func read(_ account: String) throws -> Data? {
        if let known = state.withLock({ $0.items?[account] }) { return known }
        return try source.read(account)
    }

    func write(_ data: Data, for account: String) throws { try change(account, to: data) }

    func remove(_ account: String) throws { try change(account, to: nil) }

    func accounts() throws -> [String] { try source.accounts() }

    /// Changes the Keychain first.
    ///
    /// If that fails, the next read asks the Keychain what it holds.
    private func change(_ account: String, to data: Data?) throws {
        try changes.withLock { _ in
            state.withLock {
                $0.items?[account] = nil
                $0.changed.insert(account)
            }
            if let data { try source.write(data, for: account) } else { try source.remove(account) }
            state.withLock { $0.items?[account] = data }
        }
    }
}
