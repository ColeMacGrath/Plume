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
    /// Whether the last launches got past their first page. Debug builds keep no saved page, so they never ask.
    #if DEBUG
        let restores =
            CommandLine.arguments.contains("-uitest-restore-question")
            ? RestoreWatch.example : RestoreWatch(defaults: nil)
    #else
        /// Whether the last launches got past their first page.
        let restores = RestoreWatch(defaults: .standard)
    #endif
    /// Every space, once the storage is open.
    private(set) var sessions: WindowSessions?
    /// Whether the device’s backup leaves the sealed files out.
    private(set) var leavesBackups = true
    @ObservationIgnored private var opening: Task<WindowSessions, Never>?
    @ObservationIgnored private let prepare: () async -> WindowSessions

    /// Creates the one launch that every window shares.
    ///
    /// - Parameter prepare: Opens the storage. Tests supply one that waits.
    init(prepare: @escaping () async -> WindowSessions = TouchLaunch.openStorage) { self.prepare = prepare }

    /// Opens the storage once, however many windows ask.
    ///
    /// The work belongs to the app. A window that closes while it waits stops nothing for the others.
    ///
    /// - Returns: The spaces, which say themselves when their storage can’t be read.
    @discardableResult func open() async -> WindowSessions {
        if let sessions { return sessions }
        let work = opening ?? Task { await start() }
        opening = work
        return await work.value
    }

    private func start() async -> WindowSessions {
        // Before the first sealed file, so there is never one that a backup could take along.
        leavesBackups = await Self.keepOutOfBackups()
        let registry = await prepare()
        finish(registry)
        return registry
    }

    /// Opens the encrypted storage of this device.
    ///
    /// - Returns: The spaces. Debug builds keep theirs in memory.
    static func openStorage() async -> WindowSessions {
        #if DEBUG
            return WindowSessions()
        #else
            let database = LocalStorage(), defaults = UserDefaults.standard
            let isKnown =
                defaults.string(forKey: "initialWebsiteProfile") != nil
                && defaults.stringArray(forKey: "regularWindowIDs") != nil
            var registration = isKnown ? WindowSessions.Registration.persisted : .pending
            do {
                try await ProtectedPreference.prepare(database)
                try await WindowSessions.confirmSpace(in: database)
            } catch { registration = .unavailable }
            return WindowSessions(registration: registration)
        #endif
    }

    private func finish(_ registry: WindowSessions) {
        registry.configurePreferences(settings)
        sessions = registry
        // Nothing here is needed for the first page, so it waits until the page had its turn.
        Task(priority: .background) {
            try? await Task.sleep(for: .seconds(2))
            Task.detached(priority: .background) { SessionDirectory.reclaimAbandoned() }
            startSync(registry)
        }
    }

    /// Creates the folder for sealed files and leaves it out of the device’s backup.
    ///
    /// Their key never leaves this device. A new iPhone would receive files that nobody can open.
    ///
    /// - Parameter folder: The folder that holds every sealed file, or a temporary one in tests.
    /// - Returns: Whether the system confirmed it. The next launch tries again.
    @concurrent static func keepOutOfBackups(_ folder: URL = .applicationSupportDirectory) async -> Bool {
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try folder.setResourceValues(values)
            folder.removeAllCachedResourceValues()
            return try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
        } catch {
            return false
        }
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
