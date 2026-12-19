import AppKit
import Observation

/// Shares one set of ordinary services per space without opening a hidden page.
@Observable final class SpaceDirectory {
    /// The original profile, which remains the fallback for new windows.
    let initial: UUID
    /// The current display order, with no site names from the browsing history.
    private(set) var listings: [SpaceListing]
    /// Whether a profile mutation is still pending.
    private(set) var busy = false
    /// Whether the latest operation failed.
    var failed = false
    /// The most recently active ordinary profile for auxiliary windows.
    weak var focused: WindowSessions?
    @ObservationIgnored private weak var settingsWindow: NSWindow?
    @ObservationIgnored private weak var settingsTabs: TabsModel?
    @ObservationIgnored private weak var settingsSessions: WindowSessions?

    /// Remembers the ordinary window that can receive a provider’s settings.
    ///
    /// - Parameters:
    ///   - window: The native window that owns the sidebar.
    ///   - tabs: Its visible set of tabs.
    ///   - sessions: The services of its current space.
    func rememberSettingsTarget(window: NSWindow, tabs: TabsModel, sessions: WindowSessions) {
        guard window.isKeyWindow, !tabs.isPrivate,
            settingsWindow !== window || settingsTabs !== tabs || settingsSessions !== sessions
        else { return }
        settingsWindow = window
        settingsTabs = tabs
        settingsSessions = sessions
    }

    /// Opens settings only while the originating ordinary window still owns this provider.
    ///
    /// - Parameters:
    ///   - addon: The provider selected in Extensions.
    ///   - host: The current space’s host, captured when the person clicked Settings.
    /// - Returns: True if the matching tab is now selected.
    func openSettings(_ addon: BrowserAddon, host: ExtensionHost) async -> Bool {
        guard let tabs = settingsTabs, let window = settingsWindow, let sessions = settingsSessions else {
            return false
        }
        func available() -> Bool {
            guard !Task.isCancelled, !busy, settingsWindow === window, settingsTabs === tabs,
                settingsSessions === sessions, focused === sessions, sessions.space.extensions === host,
                host.hasOptions(addon), tabs.ready, !tabs.isPrivate, window.isVisible,
                window.attachedSheet == nil, !sessions.permissions.showingQuitWarning
            else { return false }
            guard let page = tabs.current?.navigation else { return true }
            return page.peek == nil && !page.video.presenting && !page.showingAlerts && !page.showingScripts
                && page.panels.question == nil && page.panels.popup == nil
                && sessions.permissions.prompt(for: page) == nil
        }
        guard available() else { return false }
        if !tabs.selectSettings(addon) {
            guard let page = await host.openOptions(addon) else { return false }
            guard available(), tabs.openSettings(addon, page: page) else {
                page.close()
                return false
            }
        }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    @ObservationIgnored private weak var root: WindowSessions?
    @ObservationIgnored private var cached: [UUID: WindowSessions] = [:]
    @ObservationIgnored private var active: [UUID: UUID] = [:]
    /// Whether the directory was read and may be edited.
    private(set) var loaded = false
    @ObservationIgnored private var retiring: UUID?

    /// The secondary registries whose pending writes must drain before quitting.
    var others: [WindowSessions] { Array(cached.values) }

    /// Creates a directory with a safe single-profile state until storage responds.
    ///
    /// - Parameter root: The original ordinary registry.
    init(root: WindowSessions) {
        self.root = root
        initial = root.space.identifier ?? UUID()
        listings = [SpaceListing(SpaceDetails(id: initial, name: String(localized: "Personal"), position: 0))]
    }

    /// Reads metadata at startup without opening secondary website stores.
    func load() async {
        guard !loaded, !busy else { return }
        busy = true
        defer { busy = false }
        #if DEBUG
            if CommandLine.arguments.contains("-preview-spaces") {
                listings.append(SpaceListing(SpaceDetails(id: UUID(), name: "Studio", position: 1, tint: .iris)))
                listings.append(SpaceListing(SpaceDetails(id: UUID(), name: "Reading", position: 2, tint: .amber)))
            }
        #else
            guard let database = root?.store as? LocalStorage, root?.space.identifier != nil else {
                failed = true; return
            }
            do {
                let items = try await database.spaces().map(SpaceListing.init)
                guard items.contains(where: { $0.id == initial }), SpaceListing.valid(items) else {
                    failed = true
                    return
                }
                listings = items
            } catch {
                failed = true
                return
            }
        #endif
        loaded = true
        failed = false
    }

    /// The profile label and identity for ordinary settings, including temporary Debug spaces.
    var settingsProfile: SpaceListing? {
        let id = cached.first { $0.value === focused }?.key ?? initial
        return listings.first { $0.id == id }
    }

    /// Resolves the selected profile and records its visible window.
    ///
    /// - Parameters:
    ///   - id: The requested ordinary profile.
    ///   - window: A process-local identity used to protect visible windows from deletion.
    /// - Returns: The selected services or nil for an unknown or unavailable profile.
    func select(_ id: UUID, in window: UUID) -> WindowSessions? {
        guard !busy, retiring != id, listings.contains(where: { $0.id == id }), let registry = registry(id) else {
            return nil
        }
        active[window] = id
        focused = registry
        return registry
    }

    /// Releases a window's claim on a selected profile.
    ///
    /// - Parameter window: The departing window.
    func close(_ window: UUID) { active[window] = nil }

    private func registry(_ id: UUID) -> WindowSessions? {
        guard let root else { return nil }
        if id == initial { return root }
        if let existing = cached[id] { return existing }
        #if DEBUG
            let child = WindowSessions(key: nil, store: FakeTabStore())
        #else
            guard let storage = WebKitStorage(identifier: id) else { return nil }
            let child = WindowSessions(
                key: "spaceWindows." + id.uuidString, store: root.store,
                initial: SpacesModel(storage: storage, identifier: id), secondary: id)
        #endif
        cached[id] = child
        return child
    }

    /// Saves display changes together, after retiring a space explicitly selected for removal.
    ///
    /// - Parameters:
    ///   - proposed: The complete ordered display list.
    ///   - removed: The sole confirmed deletion, if any.
    /// - Returns: True after storage confirms the change.
    func save(_ proposed: [SpaceListing], removing removed: UUID?) async -> Bool {
        guard loaded, !busy, SpaceListing.valid(proposed), proposed.contains(where: { $0.id == initial }),
            Set(listings.map(\.id)).subtracting(proposed.map(\.id)) == Set([removed].compactMap { $0 }),
            retiring == nil || retiring == removed
        else { failed = true; return false }
        busy = true
        defer { busy = false }
        do {
            var windows: [UUID] = []
            if let removed {
                guard removed != initial, !active.values.contains(removed), let child = registry(removed),
                    !child.downloads.unfinished
                else { throw LocalStorage.Failure.occupied }
                retiring = removed
                if focused === child { focused = root }
                windows = try await child.retireProfile()
            }
            #if !DEBUG
                guard let database = root?.store as? LocalStorage else { throw LocalStorage.Failure.invalid }
                try await database.saveDirectory(proposed, removing: removed, windows: windows)
            #endif
            if let removed {
                cached[removed] = nil
                #if !DEBUG
                    UserDefaults.standard.removeObject(forKey: "spaceWindows." + removed.uuidString)
                #endif
            }
            listings = proposed
            retiring = nil
            failed = false
            return true
        } catch {
            failed = true
            return false
        }
    }
}
