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
    private let run: (() async throws -> Void)?
    private let defaults: UserDefaults?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var again = false

    /// Creates a disabled control unless a service was configured.
    ///
    /// - Parameters:
    ///   - defaults: Local consent and success date, omitted in tests.
    ///   - run: One account-checked round trip.
    init(defaults: UserDefaults? = nil, run: (() async throws -> Void)? = nil) {
        self.run = run
        self.defaults = defaults
        enabled = run != nil && defaults?.bool(forKey: "sync.enabled") == true
        last = defaults?.object(forKey: "sync.last") as? Date
    }

    /// Cancels pending work when consent is withdrawn.
    ///
    /// - Parameter value: The new preference on this Mac.
    func enable(_ value: Bool) {
        guard available, enabled != value else { return }
        enabled = value
        defaults?.set(value, forKey: "sync.enabled")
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
                try await run()
                try Task.checkCancellation()
                last = Date()
                defaults?.set(last, forKey: "sync.last")
                issue = nil
            } catch {
                if !Task.isCancelled { issue = (error as? SyncIssue) ?? .busy }
            }
        }
    }
}
