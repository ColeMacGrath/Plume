import AppKit

/// Shares a revocable opt-in between this build's ordinary and stdio processes.
enum AssistantAccess {
    /// An opt-in generation that invalidates previous launches and is absent when disabled.
    static let key = "assistantGrant"
    /// A change hint for open Settings windows, never used to authorize access.
    static let changes = "assistantConnections"

    /// Reads only a valid generation, failing closed for missing or malformed preferences.
    /// - Parameter defaults: This build's local preferences.
    /// - Returns: The active generation, if enabled.
    static func grant(in defaults: UserDefaults = .standard) -> UUID? {
        guard let value = defaults.object(forKey: key) as? String else { return nil }
        return UUID(uuidString: value)
    }

    /// A temporary display record for a single running Plume process.
    struct Connection: Identifiable, Equatable {
        /// The local server's process identifier.
        let id: pid_t
        /// A coarse client family, never an authenticated identity.
        let family: String
    }

    private static func marker(_ pid: pid_t = ProcessInfo.processInfo.processIdentifier) -> String {
        "assistantProcess.\(pid)"
    }

    /// Removes this process's marker at exit or before a reused PID can serve a new session.
    /// - Parameter defaults: Local preferences shared by processes of this build.
    static func disconnect(in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: marker()) != nil else { return }
        defaults.removeObject(forKey: marker())
        defaults.set(UUID().uuidString, forKey: changes)
    }

    /// Advertises only a fixed family label for this process, never arbitrary client metadata.
    /// - Parameters:
    ///   - family: A recognized display label or an empty string for unknown.
    ///   - generation: The opt-in captured at launch.
    ///   - defaults: Local preferences shared by processes of this build.
    static func report(_ family: String, generation: UUID, in defaults: UserDefaults = .standard) {
        guard grant(in: defaults) == generation else { return }
        let value = [generation.uuidString, ["Claude", "Codex"].contains(family) ? family : ""]
        guard defaults.stringArray(forKey: marker()) != value else { return }
        defaults.set(value, forKey: marker())
        defaults.set(UUID().uuidString, forKey: changes)
    }

    /// Lists running Plume processes even when a direct stdio launch lacks a launch date.
    /// - Parameter defaults: Local preferences shared by processes of this build.
    /// - Returns: One row per live session for the current opt-in.
    static func connections(in defaults: UserDefaults = .standard) -> [Connection] {
        guard let generation = grant(in: defaults), let bundle = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).compactMap { app -> Connection? in
            guard !app.isTerminated, let value = defaults.stringArray(forKey: marker(app.processIdentifier)),
                value.count == 2, value[0] == generation.uuidString, ["Claude", "Codex", ""].contains(value[1])
            else { return nil }
            return Connection(id: app.processIdentifier, family: value[1])
        }.sorted { $0.id < $1.id }
    }
}
