import Observation
// plume-allow: only UIApplication gives the extra moment to finish saving after the app leaves the screen.
import UIKit

/// Opens the encrypted storage once, while the first picture is already on screen.
@Observable final class TouchLaunch {
    /// Whether iCloud keeps the pins of this person’s devices alike.
    private(set) var sync = SyncModel()
    /// The app’s settings. They come from the system’s own store, so the first picture already follows them.
    #if DEBUG
        let settings = SettingsModel()
    #else
        /// The app’s settings.
        let settings = SettingsModel(defaults: .standard)
    #endif
    /// Every space, once the storage is open.
    private(set) var sessions: WindowSessions?
    @ObservationIgnored private var opening = false

    /// Opens the storage.
    ///
    /// Later windows find it open.
    func open() async {
        guard sessions == nil, !opening else { return }
        opening = true
        #if DEBUG
            finish(WindowSessions())
        #else
            let database = LocalStorage(), defaults = UserDefaults.standard
            let isKnown =
                defaults.string(forKey: "initialWebsiteProfile") != nil
                && defaults.stringArray(forKey: "regularWindowIDs") != nil
            var registration = isKnown ? WindowSessions.Registration.persisted : .pending
            do { try await ProtectedPreference.prepare(database) } catch { registration = .unavailable }
            finish(WindowSessions(registration: registration))
        #endif
    }

    private func finish(_ registry: WindowSessions) {
        registry.configurePreferences(settings)
        sessions = registry
        // Nothing here is needed for the first page, so it waits until the page had its turn.
        Task(priority: .background) {
            try? await Task.sleep(for: .seconds(2))
            Task.detached(priority: .background) {
                Self.keepOutOfBackups()
                SessionDirectory.reclaimAbandoned()
            }
            startSync(registry)
        }
    }

    /// Leaves the sealed files out of the device’s backup.
    ///
    /// Their key never leaves this device. A new iPhone would receive files that nobody can open.
    private nonisolated static func keepOutOfBackups() {
        var folder = URL.applicationSupportDirectory, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    private func startSync(_ registry: WindowSessions) {
        #if PLUME_CLOUD && !DEBUG
            guard let database = registry.store as? LocalStorage, let environment = SyncEnvironment.signed else {
                return
            }
            let service = CloudService()
            let model = SyncModel(defaults: .standard, environment: environment) { [weak registry] in
                guard let registry else { throw SyncIssue.busy }
                try await registry.directory.synchronize(using: service, environment: environment)
            }
            model.observeRouting(registry.proxy)
            sync = model
            registry.pinUpdate = { [weak model] in model?.changed() }
            Task {
                await database.observeChanges { Task { @MainActor in model.changed() } }
                model.changed()
            }
        #endif
    }

    /// Finishes every pending write before iOS stops the app.
    func save() {
        guard let sessions else { return }
        // The system calls the handler on the main thread when the time is up.
        let work = BackgroundWork()
        work.begin()
        Task {
            for space in [sessions] + sessions.directory.others { await space.prepareToQuit() }
            work.end()
        }
    }
}

/// The extra moment iOS gives an app that left the screen.
private final class BackgroundWork {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin() {
        id = UIApplication.shared.beginBackgroundTask { [self] in end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
