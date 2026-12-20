import AppKit
import Observation

/// Starts ordinary sessions once, after SwiftUI has entered its event loop.
@Observable final class BrowserLaunch: NSObject, NSApplicationDelegate {
    /// How the browser obtained its ordinary window identifiers.
    enum Registration {
        /// Both preferences survived a previous launch.
        case persisted
        /// A new installation or a recovered import needs a later acknowledgement.
        case pending
        /// Storage could not be verified. Keep the registry untouched.
        case unavailable
    }

    /// An offline control until ordinary storage and a signed Release service are ready.
    private(set) var sync = SyncModel()

    /// One settings model for the menus, settings window and ordinary profile services.
    #if DEBUG
        let preferences = SettingsModel()
    #else
        let preferences = SettingsModel(defaults: .standard)
    #endif

    /// The shared registry once the initial profile is safe to use.
    private(set) var sessions: WindowSessions?
    #if !DEBUG
        private let authentication = BrowserAuthentication()
    #endif

    /// Creates the registry immediately when no recovery read is necessary.
    override init() {
        super.init()
        #if DEBUG
            let registry = WindowSessions()
            registry.configurePreferences(preferences)
            sessions = registry
            if CommandLine.arguments.contains("-uitest-sync") {
                if CommandLine.arguments.contains("-uitest-sync-legacy"),
                    let fixture = UserDefaults(suiteName: "PlumeSyncFixture")
                {
                    fixture.removePersistentDomain(forName: "PlumeSyncFixture")
                    fixture.set(Data([1]), forKey: SyncEnvironment.legacyKey)
                    fixture.set(true, forKey: "sync.enabled")
                    var synced = false
                    sync = SyncModel(defaults: fixture) {
                        if synced { throw SyncIssue.missing }
                        synced = true
                    }
                } else {
                    sync = SyncModel {}
                }
            }
        #else
            if UserDefaults.standard.string(forKey: "initialWebsiteProfile") != nil,
                UserDefaults.standard.stringArray(forKey: "regularWindowIDs") != nil
            {
                let registry = WindowSessions(registration: .persisted)
                registry.configurePreferences(preferences)
                sessions = registry
            }
        #endif
    }

    #if !DEBUG
        private func start(_ registry: WindowSessions) {
            authentication.register(registry)
            registry.updates.check(registry.proxy)
            #if PLUME_CLOUD
                guard let database = registry.store as? LocalStorage, let environment = SyncEnvironment.signed else {
                    return
                }
                let service = CloudService()
                let model = SyncModel(defaults: .standard, environment: environment) { [weak registry] in
                    guard let registry else { throw SyncIssue.busy }
                    try await registry.directory.synchronize(using: service, environment: environment)
                }
                sync = model
                registry.pinUpdate = { [weak model] in model?.changed() }
                Task {
                    await database.observeChanges {
                        Task { @MainActor in model.changed() }
                    }
                    model.changed()
                }
            #endif
        }

        func applicationDidBecomeActive(_ notification: Notification) {
            sync.changed()
            if let sessions { sessions.updates.check(sessions.proxy) }
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            if let sessions {
                start(sessions)
                return
            }
            Task {
                let registration = await Self.recover { _ = try await BackupCommand.recover(database: LocalStorage()) }
                let registry = WindowSessions(registration: registration)
                registry.configurePreferences(preferences)
                sessions = registry
                start(registry)
            }
        }

        func applicationWillTerminate(_ notification: Notification) {
            authentication.cancelCurrent()
        }
    #endif

    /// Distinguishes a completed first read from a failed one without retiring an import early.
    ///
    /// - Parameter read: The isolated store operation restoring any missing preferences.
    /// - Returns: A pending registration on success, or a temporary session on failure.
    static func recover(_ read: () async throws -> Void) async -> Registration {
        do {
            try await read()
            return .pending
        } catch {
            return .unavailable
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        sessions?.applicationShouldTerminate(sender) ?? .terminateNow
    }
}
