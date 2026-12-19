import Foundation
import Observation

/// Coalesces ordinary edits and exposes only a summary in Settings.
@Observable final class SyncModel {
    /// Whether this installation has a provisioned database or an offline test double.
    var available: Bool { run != nil }
    /// The owner's explicit consent on this Mac.
    private(set) var enabled: Bool
    /// The time of the last acknowledged and locally applied merge.
    private(set) var last: Date?
    /// Whether a transfer is running.
    private(set) var running = false
    /// A local status suitable for display, without server or account details.
    private(set) var issue: SyncIssue?
    /// The database this build can access.
    let environment: SyncEnvironment
    /// Whether an older checkpoint still needs its database identified before enabling sync.
    private(set) var needsChoice: Bool
    private var source: SyncEnvironment?
    private let run: ((SyncEnvironment?) async throws -> Void)?
    private let defaults: UserDefaults?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var again = false

    /// Creates a disabled control unless a service was configured.
    ///
    /// - Parameters:
    ///   - defaults: Local consent and success date, omitted in tests.
    ///   - environment: Signed database, or the production fixture in offline tests.
    ///   - run: One account-checked round trip with the user's choice of earlier database.
    init(
        defaults: UserDefaults? = nil, environment: SyncEnvironment = .production,
        run: ((SyncEnvironment?) async throws -> Void)? = nil
    ) {
        self.run = run
        self.defaults = defaults
        self.environment = environment
        let unassigned =
            defaults?.object(forKey: SyncEnvironment.legacyKey) != nil
            && defaults?.object(forKey: environment.checkpointKey) == nil
        needsChoice = unassigned
        enabled = run != nil && !unassigned && defaults?.bool(forKey: environment.consentKey) == true
        last = defaults?.object(forKey: environment.dateKey) as? Date
    }

    /// Cancels pending work when consent is withdrawn.
    ///
    /// - Parameters:
    ///   - value: The new preference on this Mac.
    ///   - previous: The last successful environment for an untagged checkpoint.
    func enable(_ value: Bool, previous: SyncEnvironment? = nil) {
        guard available, enabled != value, !value || !needsChoice || previous != nil else { return }
        source = value && needsChoice ? previous : nil
        enabled = value
        defaults?.set(value, forKey: environment.consentKey)
        issue = nil
        if value {
            refresh()
        } else {
            again = false
            pending?.cancel()
            operation?.cancel()
        }
    }

    /// Schedules one transfer after a burst of ordinary edits.
    func changed() {
        guard enabled else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3), tolerance: .seconds(1)) } catch { return }
            self?.refresh()
        }
    }

    /// Compares both replicas on activation or explicit retry without overlapping writes.
    func refresh() {
        guard enabled, let run else { return }
        pending?.cancel()
        if running { again = true; return }
        running = true
        operation = Task { [weak self] in
            guard let self else { return }
            defer {
                running = false
                operation = nil
                if again { again = false; changed() }
            }
            do {
                try Task.checkCancellation()
                try await run(source)
                try Task.checkCancellation()
                last = Date()
                defaults?.set(last, forKey: environment.dateKey)
                needsChoice = false
                source = nil
                issue = nil
            } catch {
                if !Task.isCancelled { issue = SyncIssue.report(error) }
            }
        }
    }
}
