#if os(macOS)
    import AppKit
#endif
import Foundation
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
    #if os(macOS)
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
    #endif

    #if !PLUME_STORE
        /// Applies the person's new engine choice to just the ordinary window that opened Settings.
        /// - Parameters:
        ///   - kind: The requested default for sites without a rule.
        ///   - sessions: The space shown when the picker was used.
        func selectEngine(_ kind: EngineKind, for sessions: WindowSessions) {
            guard !busy, let choice = sessions.space.engines, choice.available, choice.standard != kind,
                focused == nil || focused === sessions
            else { return }
            choice.standard = kind
            if kind == .chromium { ChromiumEngine.shared.prepareForSelection() }
            if kind == .webKit { ChromiumEngine.shared.releaseIfUnused() }
            guard let tabs = settingsTabs, let window = settingsWindow, let page = tabs.current as? BrowserModel,
                settingsSessions === sessions, focused === sessions
            else { return }
            Task { [weak self, weak tabs, weak window, weak page, weak sessions] in
                guard let page, choice.standard == kind else { return }
                await page.followDefault(choice) { [weak self, weak tabs, weak window, weak page, weak sessions] in
                    guard let self, let tabs, let window, let page, let sessions else { return false }
                    return !self.busy && self.settingsWindow === window && self.settingsTabs === tabs
                        && self.settingsSessions === sessions && self.focused === sessions && tabs.ready
                        && tabs.current as? BrowserModel === page && !tabs.isPrivate && window.isVisible
                        && window.attachedSheet == nil && !sessions.permissions.showingQuitWarning
                        && sessions.permissions.prompt(for: page.navigation) == nil
                }
            }
        }

    #endif

    #if os(macOS)
        /// Opens settings for the provider selected in the central Settings window.
        ///
        /// - Parameters:
        ///   - addon: The selected provider.
        ///   - host: The current space’s host, captured when the person clicked Settings.
        /// - Returns: True if the matching tab is now selected.
        func openSettings(_ addon: BrowserAddon, host: ExtensionHost) async -> Bool {
            await openProviderSettings(addon, host: host) != nil
        }

        #if !PLUME_STORE
            /// Opens a Chrome extension’s own settings in the last ordinary window.
            ///
            /// - Parameter details: The extension selected in the central Settings window.
            /// - Returns: False without a usable ordinary window or a settings page.
            func openChromeSettings(_ details: ChromeExtension) -> Bool {
                guard let path = details.options, let target = settingsTarget,
                    target.tabs.openPage(path, of: details) != nil
                else {
                    return false
                }
                target.window.makeKeyAndOrderFront(nil)
                return true
            }
        #endif

        #if !PLUME_STORE
            /// Opens the Chrome Web Store in a new tab of the last ordinary window.
            func openChromeStore() {
                guard let address = URL(string: "https://chromewebstore.google.com/").flatMap(WebAddress.init) else {
                    return
                }
                openPage(address)
            }
        #endif

        /// Opens an address chosen in the central Settings window in a new tab of the last ordinary window.
        ///
        /// - Parameter address: The page to show.
        /// - Returns: False without a usable ordinary window, or when its space is full.
        @discardableResult func openPage(_ address: WebAddress) -> Bool {
            guard let target = settingsTarget, target.tabs.openTab(address, selecting: true) != nil else {
                return false
            }
            target.window.makeKeyAndOrderFront(nil)
            return true
        }

        /// The ordinary window that Settings may open a tab in now.
        ///
        /// Nil while it shows another space than the focused one, or something that waits for an answer.
        private var settingsTarget: (tabs: TabsModel, window: NSWindow, sessions: WindowSessions)? {
            guard !busy, let tabs = settingsTabs, let window = settingsWindow, let sessions = settingsSessions,
                focused === sessions, tabs.ready, !tabs.isPrivate, window.isVisible, window.attachedSheet == nil,
                !sessions.permissions.showingQuitWarning
            else { return nil }
            guard let page = tabs.current?.navigation else { return (tabs, window, sessions) }
            guard page.peek == nil, !page.video.presenting, !page.showingAlerts, !page.showingScripts,
                page.panels.question == nil, page.panels.popup == nil, sessions.permissions.prompt(for: page) == nil
            else { return nil }
            return (tabs, window, sessions)
        }

        /// Opens a provider’s isolated settings while the originating window still owns it.
        ///
        /// - Parameters:
        ///   - addon: The provider selected in Extensions or its own popup.
        ///   - host: The current space’s verified host.
        ///   - source: The originating sidebar window, absent for central Settings.
        ///   - requested: An optional address for the provider’s declared options page.
        ///   - validSource: Rechecks that the originating popup's document is still current.
        /// - Returns: The isolated settings document when selected, or nil if the request is stale or refused.
        func openProviderSettings(
            _ addon: BrowserAddon, host: ExtensionHost, from source: UUID? = nil, requested: URL? = nil,
            validSource: () -> Bool = { true }
        ) async -> ExtensionOptions? {
            guard let (tabs, window, sessions) = settingsTarget else { return nil }
            let selection = tabs.session.selection
            func available() -> Bool {
                guard !Task.isCancelled, let target = settingsTarget, target.window === window, target.tabs === tabs,
                    target.sessions === sessions
                else { return false }
                return (source == nil || (tabs.extensionWindow == source && tabs.session.selection == selection))
                    && validSource() && sessions.space.extensions === host && host.hasOptions(addon)
            }
            guard available() else { return nil }
            let existing = tabs.settings(addon)
            guard let page = await host.openOptions(addon, requested: requested, existing: existing) else { return nil }
            guard available(), tabs.settings(addon) === existing else {
                if existing == nil { page.close() }
                return nil
            }
            if existing != nil {
                guard page.show(requested), tabs.selectSettings(addon) else { return nil }
            } else if !tabs.openSettings(addon, page: page) {
                page.close()
                return nil
            }
            window.makeKeyAndOrderFront(nil)
            return page
        }
    #endif

    @ObservationIgnored private weak var root: WindowSessions?
    @ObservationIgnored private var cached: [UUID: WindowSessions] = [:]
    @ObservationIgnored private var active: [UUID: UUID] = [:]
    /// Whether the directory was read and may be edited.
    private(set) var loaded = false
    @ObservationIgnored private var retiring: UUID?
    /// Whether a deleted space still has settings on this device.
    ///
    /// Every start tries to remove them again.
    private(set) var cleanupPending = false
    /// Names deleted spaces until nothing of them is left.
    private static let retiredKey = "retiredSpaces"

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
            if CommandLine.arguments.contains("-uitest-emoji-spaces") {
                listings[0].name = "👱 Personal"
                listings.append(SpaceListing(SpaceDetails(id: UUID(), name: "🏦 Work", position: 1, tint: .iris)))
            } else if CommandLine.arguments.contains("-preview-spaces") {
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
        let retired = Self.retired
        guard !retired.isEmpty else { return }
        // The database decides. A space that is still there was never deleted.
        for id in retired where listings.contains(where: { $0.id == id }) { Self.retired.removeAll { $0 == id } }
        for id in Self.retired { await cleanUp(after: id) }
    }

    private static var retired: [UUID] {
        get { UserDefaults.standard.stringArray(forKey: retiredKey)?.compactMap(UUID.init) ?? [] }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: retiredKey)
            } else {
                UserDefaults.standard.set(newValue.map(\.uuidString), forKey: retiredKey)
            }
        }
    }

    /// Removes every setting that names a deleted space.
    ///
    /// Doing it twice changes nothing.
    private func cleanUp(after space: UUID) async {
        guard let root else { return }
        var isClean = true
        #if !PLUME_STORE
            isClean = await root.proxy.removeSpace(space)
        #endif
        if await !root.linkRules.forget(space: space) { isClean = false }
        #if os(macOS)
            handedLinks[space] = nil
            LoginVault.forget(space)
        #endif
        UserDefaults.standard.removeObject(forKey: "html.access." + space.uuidString)
        UserDefaults.standard.removeObject(forKey: HTMLPermissions.refusedKey(space))
        UserDefaults.standard.removeObject(forKey: Self.windowsKey(space))
        // Settings write to the same preferences, so this works before they are connected to the registry.
        ProtectedPreference.clear("hardening." + space.uuidString, in: .standard)
        do { try DecisionReceipt.forget(space: space) } catch { isClean = false }
        if isClean { Self.retired.removeAll { $0 == space } }
        cleanupPending = !Self.retired.isEmpty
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

    /// Goes back to the space that a window kept while private browsing covered it.
    ///
    /// A save or sync refuses an ordinary change of spaces for a moment. A window that ends private browsing can’t wait
    /// for that. If sync removed the space, the first one takes its place, because nothing can delete that one.
    ///
    /// - Parameters:
    ///   - id: The covered space.
    ///   - window: The window that kept it.
    /// - Returns: The space to show with its services, or nil once the registry is gone.
    func resume(_ id: UUID, in window: UUID) -> (listing: SpaceListing, sessions: WindowSessions)? {
        let isKept = active[window] == id && retiring != id && listings.contains { $0.id == id }
        let target = isKept ? id : initial
        guard let listing = listings.first(where: { $0.id == target }), let registry = registry(target) else {
            return nil
        }
        active[window] = target
        focused = registry
        return (listing, registry)
    }

    /// Releases a window's claim on a selected profile.
    ///
    /// - Parameter window: The departing window.
    func close(_ window: UUID) {
        active[window] = nil
        #if os(macOS)
            hosts.removeObject(forKey: window as NSUUID)
        #endif
    }

    #if os(macOS)
        /// Links that another window has to open, by the space they belong to.
        ///
        /// A window with a call can’t change spaces for a link, because that would end the call.
        private(set) var handedLinks: [UUID: [IncomingLinks.Destination]] = [:]
        @ObservationIgnored private let hosts = NSMapTable<NSUUID, NSWindow>.strongToWeakObjects()

        /// Remembers the native window of an ordinary scene, so a link can bring it to the front.
        ///
        /// - Parameters:
        ///   - host: The native window.
        ///   - window: The scene’s identity.
        func register(_ host: NSWindow, for window: UUID) {
            if hosts.object(forKey: window as NSUUID) !== host { hosts.setObject(host, forKey: window as NSUUID) }
        }

        /// Claims the first space for a scene that hasn’t chosen another one.
        ///
        /// - Parameter window: The scene’s identity.
        func open(_ window: UUID) { if active[window] == nil { active[window] = initial } }

        /// Leaves a link for another window of its space.
        ///
        /// - Parameters:
        ///   - link: The checked link with its sign-in return, if it has one.
        ///   - space: The space that its rule names.
        ///   - window: The scene that received it and keeps its call.
        /// - Returns: Whether another scene already shows that space, or nil when the link can’t wait.
        func handOver(_ link: IncomingLinks.Destination, to space: UUID, from window: UUID) -> Bool? {
            guard !busy, retiring != space, listings.contains(where: { $0.id == space }),
                handedLinks[space, default: []].count < 16
            else { return nil }
            handedLinks[space, default: []].append(link)
            return active.contains { $0.key != window && $0.value == space }
        }

        /// The space that a new window opens for a waiting link, or nil when nothing waits for one.
        var spaceAwaitingWindow: UUID? {
            listings.map(\.id).first { handedLinks[$0]?.isEmpty == false && !active.values.contains($0) }
        }

        /// Takes the links that wait for a space, and brings the window that opens them to the front.
        ///
        /// - Parameters:
        ///   - space: The space that the window shows.
        ///   - window: The scene’s identity.
        /// - Returns: The links in the order they came, once.
        func takeLinks(for space: UUID, in window: UUID) -> [IncomingLinks.Destination] {
            guard let links = handedLinks.removeValue(forKey: space) else { return [] }
            hosts.object(forKey: window as NSUUID)?.makeKeyAndOrderFront(nil)
            return links
        }
    #endif

    /// The preference with the windows of a secondary space.
    private static func windowsKey(_ id: UUID) -> String { "spaceWindows." + id.uuidString }

    private func registry(_ id: UUID) -> WindowSessions? {
        guard let root else { return nil }
        if id == initial { return root }
        if let existing = cached[id] { return existing }
        #if DEBUG
            // Tests with a real database keep their windows there, as a release does.
            let database = root.store as? LocalStorage
            let child = WindowSessions(
                key: database.map { _ in Self.windowsKey(id) }, store: database ?? FakeTabStore(), secondary: id,
                proxy: root.proxy)
        #else
            guard let storage = WebKitStorage(identifier: id) else { return nil }
            let child = WindowSessions(
                key: Self.windowsKey(id), store: root.store,
                initial: SpacesModel(storage: storage, identifier: id), secondary: id, proxy: root.proxy)
        #endif
        #if !PLUME_STORE
            child.updates = root.updates
        #endif
        if let preferences = root.preferences { child.configurePreferences(preferences) }
        child.pinUpdate = { [weak root] in root?.pinUpdate?() }
        cached[id] = child
        return child
    }

    /// Reconciles only ordinary profiles and leaves retiring spaces to the local owner.
    func synchronize(using service: any SyncService, environment: SyncEnvironment) async throws {
        await load()
        guard let root, let database = root.store as? LocalStorage, loaded, !busy, retiring == nil else {
            throw SyncIssue.busy
        }
        let links = root.linkRules
        await links.load()
        guard links.ready, !links.failed, !links.busy else { throw SyncIssue.busy }
        let original = links.rows
        var routes = [String: UUID]()
        let localApps = original.filter { row in
            if case .space(let id) = row.target {
                if listings.contains(where: { $0.id == id }) {
                    routes[row.id] = id == initial ? SyncCollection.primary : id
                }
                return false
            }
            return true
        }
        let history = try await database.syncHistory(for: environment)
        let metadata = try await database.sharedItems(initial: initial)
        var local = SyncCollection(profiles: metadata, routes: routes)
        var pins = [UUID: [SyncCollection.Pin]]()
        // Spaces whose list and windows are both gone. Their pins come back from the last sync.
        var restored = false
        for index in local.profiles.indices {
            let id = local.profiles[index].local(initial, position: index).id
            let known = history.previous?.collection.profiles.first { $0.id == local.profiles[index].id }
            // A space that never had a window or a pin needs no store. A missing list alone proves neither.
            if id != initial, cached[id] == nil, known?.pins.isEmpty != false,
                WindowRegistry(saved: UserDefaults.standard.object(forKey: Self.windowsKey(id))).isLost
            {
                continue
            }
            guard let windows = registry(id) else { throw SyncIssue.busy }
            let own = try await windows.syncedPins()
            pins[id] = own
            local.profiles[index].pins = own
            guard own.isEmpty, let known, !known.pins.isEmpty else {
                windows.confirmPins()
                continue
            }
            guard try await !windows.lacksSavedTabs() else { throw SyncIssue.invalid }
            if windows.lostWindows {
                local.profiles[index].pins = known.pins
                restored = true
            }
        }
        let state = try await SyncCheckpoint.exchange(
            local: local, previous: history.previous, service: service, boundAccount: history.account)
        try Task.checkCancellation()
        guard try await service.account() == state.account else { throw SyncIssue.account }
        try Task.checkCancellation()
        guard !busy, retiring == nil, !links.busy, links.rows == original else { throw SyncIssue.busy }
        let next = state.collection
        let proposed = next.profiles.enumerated().map { SpaceListing($0.element.local(initial, position: $0.offset)) }
        guard !next.profiles.contains(where: { $0.id == initial }),
            Set(listings.map(\.id)).isSubset(of: Set(proposed.map(\.id)))
        else { throw SyncIssue.invalid }
        let routed = next.routes.keys.sorted().compactMap { domain -> LinkRule? in
            guard let id = next.routes[domain] else { return nil }
            return LinkRule(id: domain, target: .space(id == SyncCollection.primary ? initial : id))
        }
        guard localApps.count + routed.count <= 128,
            !localApps.contains(where: { next.routes[$0.id] != nil })
        else { throw SyncIssue.invalid }
        busy = true
        defer { busy = false }
        if restored || local.profiles != next.profiles || local.routes != next.routes {
            try await database.installShared(initial: initial, previous: metadata, next: next.profiles)
            listings = proposed
            for (index, profile) in next.profiles.enumerated() {
                let id = proposed[index].id
                if pins[id] == nil && profile.pins.isEmpty { continue }
                guard let windows = registry(id) else { throw SyncIssue.busy }
                try await windows.receivePins(profile.pins, replacing: pins[id] ?? [])
            }
            if routes != next.routes {
                guard links.rows == original, !links.busy else { throw SyncIssue.busy }
                await links.replace(localApps + routed)
                guard !links.failed, links.rows == localApps + routed else { throw SyncIssue.busy }
            }
        }
        if history.previous?.revision != state.revision {
            try await database.acknowledge(state, in: environment)
        }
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
                // The next start finishes the job if Plume stops in between.
                if !Self.retired.contains(removed) { Self.retired.append(removed) }
            }
            #if !DEBUG
                guard let database = root?.store as? LocalStorage else { throw LocalStorage.Failure.invalid }
                try await database.saveDirectory(proposed, removing: removed, windows: windows)
            #endif
            if let removed {
                #if os(macOS)
                    if settingsSessions === cached[removed] {
                        settingsWindow = nil
                        settingsTabs = nil
                        settingsSessions = nil
                    }
                #endif
                cached[removed] = nil
                await cleanUp(after: removed)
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
