import Foundation
import Observation

/// Resolves incoming web links before a page can begin loading.
@Observable final class LinkRulesModel {
    /// The editor's stable ordering.
    private(set) var rows: [LinkRule] = []
    /// Whether verified rules are available for routing.
    private(set) var ready = false
    /// Whether a write or load is in progress.
    private(set) var busy = false
    /// Whether the last storage operation failed.
    private(set) var failed = false
    @ObservationIgnored private var lookup: [String: LinkRule.Target] = [:]
    private let storage: LocalStorage?
    @ObservationIgnored private var loading: Task<Void, Never>?

    /// Creates a shared rule set for this installation.
    ///
    /// - Parameter storage: Encrypted persistence, absent in disposable previews.
    init(storage: LocalStorage?) { self.storage = storage }

    #if DEBUG
        /// Creates a verified, disposable list for the editor canvas.
        ///
        /// - Parameter sample: Local preview destinations only.
        convenience init(sample: [LinkRule]) {
            self.init(storage: nil)
            if Self.valid(sample) { install(sample) }
        }
    #endif

    /// Whether there are saved rules that this installation can’t open.
    var isUnreadable: Bool { failed && !ready && !busy }

    /// Removes the unreadable rules after the person agreed to it, and starts with an empty list.
    ///
    /// - Parameter environments: The sync histories to forget with them.
    func startOver(environments: [SyncEnvironment] = [.development, .production]) async {
        guard isUnreadable else { return }
        do { try await storage?.discardLinks(environments: environments) } catch { return }
        await load()
    }

    /// Loads once for concurrent windows, rejecting corrupt and duplicate destinations.
    func load() async {
        if ready { return }
        if let loading { await loading.value; return }
        busy = true
        let job = Task {
            defer { busy = false }
            do {
                #if !DEBUG
                    guard storage != nil else { throw LocalStorage.Failure.invalid }
                #endif
                let records = try await storage?.linkRules() ?? []
                guard Self.valid(records) else { throw LocalStorage.Failure.invalid }
                install(records)
            } catch { failed = true }
        }
        loading = job
        await job.value
        loading = nil
    }

    private static func valid(_ list: [LinkRule]) -> Bool {
        guard list.count <= 128, Set(list.map(\.id)).count == list.count else { return false }
        return list.allSatisfy { rule in
            guard LinkRule.domain(rule.id) == rule.id else { return false }
            if case .browser(let app) = rule.target { return app.valid }
            return true
        }
    }

    private func install(_ records: [LinkRule]) {
        rows = records
        lookup = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.target) })
        ready = true
        failed = false
    }

    /// Replaces only a valid, distinct set of rules.
    ///
    /// - Parameter list: The complete proposed collection.
    func replace(_ list: [LinkRule]) async {
        guard ready, !busy, Self.valid(list) else { return }
        busy = true
        defer { busy = false }
        do {
            #if !DEBUG
                guard storage != nil else { throw LocalStorage.Failure.invalid }
            #endif
            try await storage?.saveLinks(list)
            install(list)
        } catch { failed = true }
    }

    /// Removes the rules that open links in a deleted space.
    ///
    /// - Parameter space: The space that is gone.
    /// - Returns: False when the rules can’t be read or saved, so some may be left.
    func forget(space: UUID) async -> Bool {
        await load()
        guard ready else { return false }
        let kept = rows.filter { $0.target != .space(space) }
        if kept.count < rows.count { await replace(kept) }
        return !rows.contains { $0.target == .space(space) }
    }

    /// Resolves a checked authority with no suffix or substring matching.
    ///
    /// - Parameter address: The incoming, cleaned destination.
    /// - Returns: The selected target or nil when there is no rule.
    func match(_ address: WebAddress) -> LinkRule.Target? {
        guard address.url.scheme?.lowercased() == "https" else { return nil }
        return lookup[address.authority]
    }
}
