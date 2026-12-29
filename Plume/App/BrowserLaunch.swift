import AppKit
import Observation

/// Starts ordinary sessions once, after SwiftUI has entered its event loop.
@Observable final class BrowserLaunch: NSObject, NSApplicationDelegate {
    /// The state of the saved window identifiers, shared with iPhone and iPad.
    typealias Registration = WindowSessions.Registration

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
        /// Keeps backup commands out while this browser uses the database.
        private var lock: FileHandle?
    #endif

    /// Prepares offline Debug sessions immediately.
    ///
    /// Ordinary sessions wait for the installation key.
    override init() {
        super.init()
        Task.detached(priority: .background) { SessionDirectory.reclaimAbandoned() }
        #if DEBUG
            let registry = WindowSessions()
            registry.configurePreferences(preferences)
            sessions = registry
            if CommandLine.arguments.contains("-uitest-sync") {
                let asks = CommandLine.arguments.contains("-uitest-sync-notice")
                if asks || CommandLine.arguments.contains("-uitest-sync-legacy"),
                    let fixture = UserDefaults(suiteName: "PlumeSyncFixture")
                {
                    fixture.removePersistentDomain(forName: "PlumeSyncFixture")
                    fixture.set(Data([1]), forKey: SyncEnvironment.legacyKey)
                    fixture.set(true, forKey: "sync.enabled")
                    // The answer of an earlier run is still in the Keychain.
                    let choice = SealedSwitch(
                        key: SyncEnvironment.production.consentKey, safe: false, defaults: fixture)
                    if asks { try? choice.forget() } else { choice.write(false) }
                    var synced = false
                    sync = SyncModel(defaults: fixture) {
                        if synced { throw SyncIssue.missing }
                        synced = true
                    }
                } else {
                    sync = SyncModel {}
                }
            }
        #endif
    }

    #if !DEBUG
        private func start(_ registry: WindowSessions) {
            authentication.register(registry)
            #if !PLUME_STORE
                registry.updates.check(registry.proxy)
            #endif
            #if PLUME_CLOUD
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
                    await database.observeChanges {
                        Task { @MainActor in model.changed() }
                    }
                    model.changed()
                }
            #endif
        }

        func applicationDidBecomeActive(_ notification: Notification) {
            sync.changed()
            #if !PLUME_STORE
                if let sessions { sessions.updates.check(sessions.proxy) }
            #endif
        }

        func applicationDidFinishLaunching(_ notification: Notification) {
            Task {
                let database = LocalStorage()
                let persisted =
                    UserDefaults.standard.string(forKey: "initialWebsiteProfile") != nil
                    && UserDefaults.standard.stringArray(forKey: "regularWindowIDs") != nil
                let result = await Self.recover {
                    lock = try await BackupCommand.enter()
                    try await ProtectedPreference.prepare(database)
                    if !persisted { _ = try await BackupCommand.recover(database: database) }
                    try await WindowSessions.confirmSpace(in: database)
                }
                let registration: Registration = result == .pending && persisted ? .persisted : result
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
