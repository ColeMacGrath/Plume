import Foundation
import Observation

/// Coalesces ordinary edits and exposes only a summary in Settings.
@Observable final class SyncModel {
    /// Whether this installation has a provisioned database or an offline test double.
    var available: Bool { run != nil }
    /// Whether sync is on for this device.
    ///
    /// It starts on. Turning it off, or a saved choice that something else changed, keeps it off.
    private(set) var enabled: Bool
    /// Whether the person still has to hear that sync is on.
    ///
    /// Nothing leaves the device before that.
    private(set) var needsNotice: Bool
    /// The window that shows the notice, until a person answers there.
    private(set) var noticeWindow: UUID?
    /// The time of the last acknowledged and locally applied merge.
    private(set) var last: Date?
    /// Whether a transfer is running.
    private(set) var running = false
    /// A local status suitable for display, without server or account details.
    private(set) var issue: SyncIssue?
    private let environment: SyncEnvironment
    private let run: (() async throws -> Void)?
    private let defaults: UserDefaults?
    private let consent: SealedSwitch?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var operation: Task<Void, Never>?
    private var again = false
    private weak var routing: ProxyController?
    @ObservationIgnored private var routeObserver: UUID?

    /// Whether an enabled sync must wait for the user's routing choice.
    ///
    /// Rules that were there and are gone count as a no.
    var pausedForProxy: Bool { !(routing?.allowsCloud ?? (routeObserver == nil)) }

    /// Cancels in-flight work on a policy change and resumes when consent and routing agree.
    ///
    /// - Parameter proxy: The shared browser controller for this installation.
    func observeRouting(_ proxy: ProxyController) {
        if let routeObserver { routing?.removeObserver(routeObserver) }
        routing = proxy
        routeObserver = proxy.addObserver { [weak self] in
            guard let self else { return }
            pending?.cancel()
            operation?.cancel()
            again = false
            if !pausedForProxy { changed() }
        }
    }

    /// Creates a disabled control unless a service was configured.
    ///
    /// - Parameters:
    ///   - defaults: Local consent and success date, omitted in tests.
    ///   - environment: Signed database, or the production fixture in offline tests.
    ///   - scope: Sets one test’s receipts apart from the others.
    ///   - run: One account-checked round trip.
    init(
        defaults: UserDefaults? = nil, environment: SyncEnvironment = .production, scope: String = "",
        run: (() async throws -> Void)? = nil
    ) {
        self.run = run
        self.defaults = defaults
        self.environment = environment
        consent = defaults.map {
            SealedSwitch(key: environment.consentKey, safe: false, defaults: $0, scope: scope)
        }
        let isFresh = run != nil && consent?.isUndecided == true
        needsNotice = isFresh
        enabled = isFresh || run != nil && consent?.read() == true
        last = defaults?.object(forKey: environment.dateKey) as? Date
    }

    /// Cancels pending work when consent is withdrawn.
    ///
    /// - Parameter value: The local sync preference for this database.
    func enable(_ value: Bool) {
        guard available, enabled != value else { return }
        needsNotice = false
        enabled = value
        if value { startOver() }
        consent?.write(value)
        issue = nil
        if value {
            refresh()
        } else {
            again = false
            pending?.cancel()
            operation?.cancel()
        }
    }

    /// Lets the first window in front show the notice.
    ///
    /// - Parameter window: The window that came to the front.
    func claimNotice(for window: UUID) {
        guard needsNotice, noticeWindow == nil else { return }
        noticeWindow = window
    }

    /// Frees the notice for another window.
    ///
    /// - Parameter window: The window that closed, or left the screen of an iPhone or iPad.
    func releaseNotice(from window: UUID) {
        if noticeWindow == window { noticeWindow = nil }
    }

    /// Starts the first transfer once the person knows that sync is on.
    func confirm() {
        guard needsNotice else { return }
        needsNotice = false
        startOver()
        consent?.write(true)
        refresh()
    }

    /// Lets the person begin again when the saved copy of the last sync is gone or can’t be opened.
    ///
    /// Without this, preferences that were deleted outside Plume, or that came from another device, would keep sync
    /// from ever working again. Nothing is lost, because a first sync only adds items.
    private func startOver() {
        guard let defaults, !hasUsableHistory(in: defaults) else { return }
        do { try DurableRecord.remove(environment.checkpointKey, in: defaults) } catch { return }
        defaults.removeObject(forKey: environment.dateKey)
        last = nil
    }

    /// Whether the last sync can still be read.
    ///
    /// A locked key is no answer, so the saved copy stays.
    private func hasUsableHistory(in defaults: UserDefaults) -> Bool {
        let key = environment.checkpointKey
        do {
            guard let bytes = try DurableRecord.current(key, limit: SyncCollection.limit + 28, in: defaults) else {
                return false
            }
            guard let cipher = ProtectedPreference.cipher else { return true }
            _ = try cipher.open(bytes, for: key, limit: SyncCollection.limit)
            return true
        } catch {
            return error as? LocalStorage.Failure != .invalid
        }
    }

    /// Schedules one transfer after a burst of ordinary edits.
    func changed() {
        guard enabled, !needsNotice, !pausedForProxy else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3), tolerance: .seconds(1)) } catch { return }
            self?.refresh()
        }
    }

    /// Compares both replicas on activation or explicit retry without overlapping writes.
    func refresh() {
        guard enabled, !needsNotice, !pausedForProxy, let run else { return }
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
                defaults?.set(last, forKey: environment.dateKey)
                issue = nil
            } catch {
                if !Task.isCancelled { issue = SyncIssue.report(error) }
            }
        }
    }
}
