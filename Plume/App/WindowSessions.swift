#if os(macOS)
    import AppKit
#endif
import Foundation

/// Coordinates ordinary window identities and waits for local saves before quitting.
final class WindowSessions: NSObject {
    /// How the browser obtained its ordinary window identifiers.
    enum Registration {
        /// Both preferences survived a previous launch.
        case persisted
        /// A new installation or a recovered import needs a later acknowledgement.
        case pending
        /// Storage could not be verified. Keep the registry untouched.
        case unavailable
    }

    /// Receives pin changes from ordinary tabs in any profile.
    var pinUpdate: (() -> Void)?
    private let key: String?
    /// Storage shared by this process's ordinary windows.
    let store: any TabStore
    /// Per-space lookup shared by all ordinary windows of the initial session.
    lazy var directory = SpaceDirectory(root: self)
    #if DEBUG && os(macOS)
        /// The nonrestoring queue for the offline mini-window preview.
        lazy var mini = MiniLinks()
    #endif
    /// Per-space local notification grants, never restored.
    let siteNotifications = SiteNotificationsModel()
    /// The user-selected destinations shared by ordinary windows.
    lazy var linkRules = LinkRulesModel(storage: store as? LocalStorage)
    /// Shared proxy rules, per-space routing, and hard kill switch across all windows.
    let proxy: ProxyController

    #if !PLUME_STORE
        /// The one release check of this process, shared by the windows of every space.
        ///
        /// ``SpaceDirectory`` hands the first registry’s check to every other space before anything reads it.
        lazy var updates = BrowserUpdates()
    #endif
    /// The tab storage namespace for this particular registry.
    private(set) lazy var windowStore: any TabStore = {
        if let secondary, let database = store as? LocalStorage {
            return SpaceTabs(owner: secondary, database: database)
        }
        return store
    }()
    private var secondary: UUID?
    private var retiringWindows: [UUID]?
    /// The initial space for ordinary windows in this process.
    let space: SpacesModel
    /// The app preferences shared with other ordinary registries.
    private(set) var preferences: SettingsModel?

    /// Connects ordinary services to the app preferences before opening a document.
    /// - Parameter preferences: The shared settings for ordinary browser windows.
    func configurePreferences(_ preferences: SettingsModel) {
        self.preferences = preferences
        space.configureTrackingDefault(preferences.trackingDefault)
    }

    /// Session choices shared only by windows using the initial space.
    let permissions: SitePanelModel
    /// Website script restrictions for ordinary tabs, absent on storage failure.
    let scripts: ScriptPolicy?
    /// Local HTTPS-first exceptions, never supplied to private windows or sign-in pages.
    private(set) var httpExceptions = HTTPExceptions()
    /// Completed visits for the ordinary Release profile only.
    let history: LibraryModel?
    /// Download ownership survives switching or closing the initiating tab.
    let downloads: DownloadsModel = {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-transfers") {
                return DownloadsModel.example()
            }
        #endif
        return DownloadsModel(location: WindowSessions.downloadLocation)
    }()

    /// The person's download folder, absent while UI tests run on a Mac so fixtures never write there.
    ///
    /// On iPhone and iPad the folder belongs to the app, so tests can use it.
    static var downloadLocation: DownloadLocation? {
        #if DEBUG && os(macOS)
            if CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest") }) { return nil }
        #endif
        return .shared
    }
    private var temporaryLists = [ObjectIdentifier: DownloadsModel]()
    private var draining = [ObjectIdentifier: Task<Void, Never>]()

    /// Includes a private transfer list in quit handling without registering a restorable window.
    ///
    /// - Parameter list: The temporary downloads for one window.
    func watch(_ list: DownloadsModel) {
        guard list.privateWindow, !list.closing else { return }
        temporaryLists[ObjectIdentifier(list)] = list
    }

    /// Drains work after a private window closes, even if the app is about to quit.
    ///
    /// - Parameter list: The private downloads whose window was dismissed.
    func finish(_ list: DownloadsModel) {
        let id = ObjectIdentifier(list)
        guard temporaryLists.removeValue(forKey: id) != nil else { return }
        draining[id] = Task { [weak self] in
            await list.end()
            self?.draining[id] = nil
        }
    }

    private var available: [UUID] = []
    private var pendingDeletion = Set<UUID>()
    private var live: [UUID: TabsModel] = [:]
    private var closing: [UUID: Task<Void, Never>] = [:]
    private var termination: Task<Void, Never>?
    private var preservingWindows = false
    private var approvedLoss = Set<String>()

    #if DEBUG
        /// The disposable library shared by ordinary Debug windows.
        let previewLibrary = LibraryAccess.disposable()

        /// Creates a registry for controlled settings and visit writes.
        ///
        /// - Parameters:
        ///   - scripts: Test rules with an injected writer.
        ///   - key: Disposable window registry key.
        ///   - history: Optional test recorder.
        ///   - permissions: Permission session with an isolated grant store.
        init(
            testing scripts: ScriptPolicy, key: String? = nil, history: LibraryModel? = nil,
            permissions: SitePanelModel = SitePanelModel()
        ) {
            self.permissions = permissions
            self.key = key
            store = FakeTabStore()
            space = SpacesModel(storage: WebKitStorage())
            proxy = ProxyController()
            self.scripts = scripts
            self.history = history
            super.init()
            space.configureProxy(proxy, spaceID: space.identifier)
        }
    #endif

    #if DEBUG
        /// Synthetic proxy rules that a UI test asked for.
        private static var sampleRules: ProxyController? {
            #if PLUME_STORE
                return nil
            #else
                guard CommandLine.arguments.contains("-uitest-proxy") else { return nil }
                let server = ProxyEndpoint(name: "Corp Proxy", scheme: .http, host: "127.0.0.1", port: 9090)
                var sample = ProxyConfigurationSet()
                sample.endpoints = [server]
                if let rule = ProxyRule(rawPattern: "corp.example", action: .proxy(server.id)) {
                    sample.globalRules = [rule]
                }
                return ProxyController(initial: sample)
            #endif
        }
    #endif

    #if DEBUG
        /// Creates an isolated preview or test registry.
        override convenience init() {
            if let value = UserDefaults.standard.string(forKey: "uitest-session"), let id = UUID(uuidString: value) {
                self.init(
                    key: "testWindows-" + id.uuidString,
                    store: LocalTabStore(
                        location: URL.temporaryDirectory.appending(path: id.uuidString + ".store"),
                        keys: WindowTestKeys()))
            } else {
                self.init(key: nil, store: FakeTabStore())
            }
        }
    #else
        /// Creates an ordinary registry after the startup decision.
        ///
        /// - Parameter registration: The state of the durable identifiers before window creation.
        convenience init(registration: Registration) {
            if registration == .unavailable {
                let unavailable = LocalStorage(
                    keys: LocalStorage.storageKeys,
                    open: { throw LocalStorage.Failure.invalid },
                    verifyOwner: { _, _ in throw LocalStorage.Failure.invalid })
                self.init(key: nil, store: unavailable, initial: SpacesModel(storage: WebKitStorage()))
                return
            }
            let initial = Self.regularSpace(key: "initialWebsiteProfile")
            let database = LocalStorage(initialSpace: initial.identifier, acknowledge: registration == .persisted)
            self.init(key: "regularWindowIDs", store: database, initial: initial)
        }
    #endif

    /// Creates a registry and retries incomplete deletions before reusing any window identity.
    ///
    /// - Parameters:
    ///   - key: The defaults key for window identities, or nil for an ephemeral registry.
    ///   - store: The database associated with these identities.
    ///   - initial: The website profile registered with this database.
    ///   - secondary: The namespace for additional spaces, absent in the initial registry.
    ///   - proxy: Shared proxy controller reused by secondary spaces.
    init(
        key: String?, store: any TabStore, initial: SpacesModel? = nil, secondary: UUID? = nil,
        proxy: ProxyController? = nil
    ) {
        self.secondary = secondary
        #if DEBUG
            if let proxy {
                self.proxy = proxy
            } else if let sample = Self.sampleRules {
                self.proxy = sample
            } else {
                self.proxy = ProxyController()
            }
            let previewID = secondary ?? UUID()
            space = SpacesModel(storage: WebKitStorage(preview: previewID), identifier: previewID)
            if CommandLine.arguments.contains("-uitest-history-failure") {
                let unavailable = LocalStorage(
                    keys: FakeStorageKeys(), open: { throw LocalStorage.Failure.invalid },
                    verifyOwner: { _, _ in throw LocalStorage.Failure.invalid })
                history = LibraryModel(space: UUID(), store: unavailable)
                if let address = AddressInput.destination("example.com/") { history?.record(address, title: nil) }
            } else {
                history = nil
            }
            if CommandLine.arguments.contains("-uitest-saved-location") {
                let profile = UUID()
                let key = LocalLocationStore.key("birds.example", space: profile)
                permissions = SitePanelModel(space: profile, store: FakeLocationStore(grants: [key: .forever]))
            } else {
                permissions = SitePanelModel()
            }
            if CommandLine.arguments.contains("-uitest-script-save-failure") {
                var failOnce = true
                scripts = ScriptPolicy(write: { _ in
                    if failOnce {
                        failOnce = false
                        throw LocalStorage.Failure.invalid
                    }
                })
            } else if CommandLine.arguments.contains("-preview-overview-saved") {
                scripts = ScriptPolicy(read: { ["tidewater.example"] })
            } else {
                scripts = ScriptPolicy()
            }
        #else
            space = initial ?? Self.regularSpace(key: "initialWebsiteProfile")
            if let proxy {
                self.proxy = proxy
            } else {
                #if PLUME_STORE
                    self.proxy = ProxyController()
                #else
                    self.proxy =
                        (store as? LocalStorage).map {
                            ProxyController(
                                store: LocalProxyStore(storage: $0), credentials: KeychainProxyCredentials())
                        } ?? ProxyController()
                #endif
            }
            history = (store as? any LibraryStore).flatMap { LibraryModel(space: initial?.identifier, store: $0) }
            if let id = space.identifier, let metadata = store as? LocalStorage {
                permissions = SitePanelModel(space: id, store: LocalLocationStore(space: id, storage: metadata))
                scripts = Self.scriptPolicy(for: id, store: metadata)
                httpExceptions = HTTPExceptions(
                    read: {
                        guard let value = try await metadata.spaces().first(where: { $0.id == id }) else {
                            throw LocalStorage.Failure.invalid
                        }
                        return value.httpSites
                    },
                    save: { try await metadata.updateHTTP($0, in: id) })
            } else {
                permissions = SitePanelModel()
                scripts = nil
            }
        #endif
        self.key = key
        self.store = store
        super.init()
        space.configureProxy(self.proxy, spaceID: secondary ?? space.identifier)
        if let owner = secondary ?? space.identifier {
            #if DEBUG
                space.proxyBridge?.htmlPermissions = HTMLPermissions(space: owner, storage: nil)
            #else
                if let database = store as? LocalStorage {
                    space.proxyBridge?.htmlPermissions = HTMLPermissions(space: owner, storage: database)
                }
            #endif
        }
        #if !DEBUG
            if let owner = space.identifier, let storage = store as? LocalStorage {
                #if os(macOS)
                    space.configureApprovals(storage)
                #endif
                downloads.archive = DownloadArchive(storage: storage, space: owner)
            }
            #if !PLUME_STORE
                Task { [proxy = self.proxy] in await proxy.load() }
            #endif
        #endif
        guard let key else { return }
        let registry = WindowRegistry(UserDefaults.standard.stringArray(forKey: key) ?? [])
        available = registry.available
        pendingDeletion = registry.pendingDeletion
        let registryStore = windowStore
        for id in pendingDeletion {
            closing[id] = Task { [weak self] in
                do {
                    try await registryStore.save(TabSession(tabs: [], selection: nil), for: id)
                    self?.deleted(id)
                } catch {
                    // Leave the marker in place for the next launch.
                }
                self?.closing[id] = nil
            }
        }
    }

    /// Connects one ordinary profile to its stored script rules.
    ///
    /// - Parameters:
    ///   - id: The space identity assigned to this window group.
    ///   - store: The local metadata service.
    /// - Returns: Rules shared by all ordinary pages in the group.
    static func scriptPolicy(for id: UUID, store: any SpaceStore) -> ScriptPolicy {
        ScriptPolicy(
            readSpace: {
                guard let details = try await store.spaces().first(where: { $0.id == id }) else {
                    throw LocalStorage.Failure.invalid
                }
                return (details.blockedScripts, details.autoplaySites)
            },
            saveAutoplay: { sites in
                if let local = store as? LocalStorage { return try await local.updateAutoplay(sites, in: id) }
                guard var details = try await store.spaces().first(where: { $0.id == id }) else {
                    throw LocalStorage.Failure.invalid
                }
                details.autoplaySites = sites
                try await store.saveSpace(details)
            },
            write: { sites in
                if let local = store as? LocalStorage { return try await local.updateScripts(sites, in: id) }
                guard var details = try await store.spaces().first(where: { $0.id == id }) else {
                    throw LocalStorage.Failure.invalid
                }
                details.blockedScripts = sites
                try await store.saveSpace(details)
            })
    }

    /// Reopens the initial profile or generates a fresh one if its identifier is unusable.
    ///
    /// - Parameter key: The app preference holding the opaque profile identifier.
    /// - Returns: An unopened space. Invalid generated identifiers fall back to memory only.
    static func regularSpace(key: String) -> SpacesModel {
        if let raw = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: raw),
            let storage = WebKitStorage(identifier: id)
        {
            return SpacesModel(storage: storage, identifier: id)
        }
        let id = UUID()
        guard let storage = WebKitStorage(identifier: id) else { return SpacesModel(storage: WebKitStorage()) }
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return SpacesModel(storage: storage, identifier: id)
    }

    private func deleted(_ id: UUID) {
        pendingDeletion.remove(id)
        remember()
    }

    /// Waits for all window close writes started before this call.
    func finishClosing() async {
        for operation in Array(closing.values) { await operation.value }
    }

    /// Assigns one saved session to a window, even when macOS omits scene restoration.
    ///
    /// - Parameters:
    ///   - requested: The scene identifier supplied by SwiftUI, if available.
    ///   - tabs: The window's tab list.
    /// - Returns: The identity used to load and save the window.
    func attach(_ requested: UUID?, tabs: TabsModel) -> UUID {
        if let existing = live.first(where: { $0.value === tabs }) { return existing.key }
        let id: UUID
        if let requested {
            id = available.contains(requested) ? requested : UUID()
        } else {
            id = available.first ?? UUID()
        }
        available.removeAll { $0 == id }
        live[id] = tabs
        tabs.pinsChanged = { [weak self] in self?.pinUpdate?() }
        remember()
        return id
    }

    /// Forgets the closed tabs of every window in this space after history was deleted.
    func forgetClosedTabs() {
        for tabs in live.values { tabs.forgetClosed() }
    }

    /// Retains closed pins after a successful write when a window closes.
    ///
    /// - Parameter tabs: The departing window.
    func detach(_ tabs: TabsModel) {
        guard let id = live.first(where: { $0.value === tabs })?.key else { return }
        live[id] = nil
        if termination == nil && !preservingWindows {
            savePins(tabs, id: id)
        }
        tabs.shutdown()
    }

    #if os(iOS)
        /// Keeps every tab of a window that iPad closed, for the next window that opens.
        ///
        /// On iPhone and iPad a closed window is not a decision about its tabs, so nothing is forgotten.
        ///
        /// - Parameter tabs: The departing window.
        func park(_ tabs: TabsModel) {
            guard let id = live.first(where: { $0.value === tabs })?.key else { return }
            live[id] = nil
            closing[id] = Task { [weak self] in
                await tabs.flush()
                tabs.shutdown()
                self?.available.insert(id, at: 0)
                self?.closing[id] = nil
                self?.remember()
            }
        }
    #endif

    private func savePins(_ tabs: TabsModel, id: UUID) {
        pendingDeletion.insert(id)
        remember()
        let retained = tabs.retainPinsOnClose()
        if !retained { tabs.discardWindow() }
        closing[id] = Task { [weak self] in
            await tabs.flush()
            if !tabs.storageFailed {
                if retained { self?.available.insert(id, at: 0) }
                self?.deleted(id)
            }
            self?.closing[id] = nil
        }
    }

    /// Closes ordinary pages only after the last opportunity to cancel quit.
    func closeForQuit() async {
        preservingWindows = true
        for (id, tabs) in live {
            savePins(tabs, id: id)
            tabs.shutdown()
        }
        live.removeAll()
        await finishClosing()
        confirmQuit()
    }

    private func remember() {
        if let key {
            let saved = (Array(live.keys) + available).filter { !pendingDeletion.contains($0) }.map(\.uuidString)
            let removed = pendingDeletion.map { "-" + $0.uuidString }
            UserDefaults.standard.set(saved + removed, forKey: key)
        }
    }

    /// Returns pins by ordinary window, avoiding any website load.
    func sharedPins() async throws -> [UUID: [SyncCollection.Pin]] {
        guard !preservingWindows, termination == nil, closing.isEmpty, pendingDeletion.isEmpty else {
            throw SyncIssue.busy
        }
        var result: [UUID: [SyncCollection.Pin]] = [:]
        for (id, model) in live {
            guard model.ready, !model.isPrivate, !model.storageFailed else { throw SyncIssue.busy }
            result[id] = Self.destinations(model.session)
        }
        for id in available {
            guard let saved = try await windowStore.load(id), available.contains(id) else { throw SyncIssue.busy }
            result[id] = Self.destinations(saved)
        }
        return result
    }

    private static func destinations(_ session: TabSession) -> [SyncCollection.Pin] {
        session.tabs.compactMap { tab in
            guard tab.pinned, !tab.transient, let url = tab.savedAddress?.url,
                url.scheme == "https", !WebKitPage.signInAddress(url)
            else { return nil }
            return SyncCollection.Pin(
                id: tab.id, address: url.absoluteString, customName: tab.customName, artwork: tab.artwork)
        }
    }

    /// Preserves existing window ownership and adds newly received pins to one ordinary window.
    func receivePins(_ pins: [SyncCollection.Pin], replacing previous: [UUID: [SyncCollection.Pin]]) async throws {
        guard try await sharedPins() == previous else { throw SyncIssue.busy }
        let target = live.keys.sorted().first ?? available.first ?? UUID()
        var owners: [UUID: UUID] = [:]
        for (window, items) in previous {
            for item in items { owners[item.id] = window }
        }
        let groups = Dictionary(grouping: pins) { owners[$0.id] ?? target }
        for window in Set(groups.keys).union(previous.keys) {
            let old = previous[window] ?? []
            let new = groups[window] ?? []
            guard new != old else { continue }
            try Task.checkCancellation()
            let additions: [Tab] = try new.map {
                guard let url = URL(string: $0.address, encodingInvalidCharacters: false),
                    let address = WebAddress(url),
                    url.scheme == "https"
                else { throw SyncIssue.invalid }
                return Tab(
                    id: $0.id, address: address, pinned: true, customName: $0.customName,
                    artwork: $0.artwork, state: .closed)
            }
            let managed = Set(old.map(\.id))
            if let model = live[window] {
                guard Self.destinations(model.session) == old else { throw SyncIssue.busy }
                try model.applyPins(managed: managed, incoming: additions)
                await model.flush()
                guard !model.storageFailed else { throw SyncIssue.busy }
            } else {
                let saved = try await windowStore.load(window) ?? TabSession(tabs: [], selection: nil)
                guard Self.destinations(saved) == old, live[window] == nil, closing[window] == nil,
                    available.contains(window) || previous[window] == nil
                else { throw SyncIssue.busy }
                let untouched = saved.tabs.filter { $0.pinned && !managed.contains($0.id) }
                let previousTabs = Dictionary(uniqueKeysWithValues: saved.tabs.map { ($0.id, $0) })
                let closed =
                    additions.map { pin in
                        if var old = previousTabs[pin.id], old.address == pin.address {
                            old.customName = pin.customName
                            if old.artwork != pin.artwork { old.artwork = pin.artwork }
                            return old
                        }
                        return pin
                    } + untouched
                guard closed.count <= 1000, Set(closed.map(\.id)).count == closed.count,
                    saved.tabs.allSatisfy({ $0.state == .closed })
                else { throw SyncIssue.busy }
                try await windowStore.save(TabSession(tabs: closed, selection: nil), for: window)
                guard live[window] == nil else { throw SyncIssue.busy }
                if closed.isEmpty {
                    available.removeAll { $0 == window }
                } else if !available.contains(window) {
                    available.append(window)
                }
                remember()
            }
        }
    }

    /// Retries interrupted tab writes and waits for pending site settings.
    func prepareToQuit() async {
        // A page can commit or a grant can expire while another store is saving.
        // Only repeat for new work. A failed write that exhausted its retry is settled.
        repeat {
            for tabs in live.values { await tabs.flush() }
            await finishClosing()
            await scripts?.flush()
            await permissions.flushLocation()
            await history?.flush()
        } while live.values.contains(where: { $0.hasPendingWrite }) || history?.hasPendingWrite == true
            || !closing.isEmpty || scripts?.saving == true || permissions.hasPendingLocationWork
    }

    /// Prevents restoring stale sessions and ends location access after the last chance to cancel.
    func confirmQuit() {
        preservingWindows = true
        for (id, tabs) in live where tabs.hasUnsavedChanges {
            pendingDeletion.insert(id)
        }
        remember()
        permissions.endLocationSessions()
    }

    /// Drains and removes inactive website data before deleting its local records.
    ///
    /// - Returns: IDs requiring authenticated tab deletion in the same transaction as the directory.
    /// - Throws: A storage error, including an unconfirmed website removal.
    func retireProfile() async throws -> [UUID] {
        await prepareToQuit()
        if retiringWindows == nil { retiringWindows = Array(live.keys) + available + Array(pendingDeletion) }
        for tabs in live.values { tabs.shutdown() }
        live.removeAll()
        permissions.endLocationSessions()
        await permissions.flushLocation()
        await downloads.end()
        await downloads.clear()
        #if !DEBUG
            guard let secondary, let database = store as? LocalStorage else { throw LocalStorage.Failure.invalid }
            try await LocalLocationStore(space: secondary, storage: database).erase()
        #endif
        try await space.remove()
        return retiringWindows ?? []
    }

    #if os(macOS)
        /// Requests quit again, consenting only to loss of the blocks currently in memory.
        func quitWithoutSaving() {
            guard permissions.showingQuitWarning, let scripts else { return }
            approvedLoss = scripts.unsavedBlocks
            defer { approvedLoss.removeAll() }
            NSApplication.shared.terminate(nil)
        }

        private func confirmTemporaryBlocks() -> Bool {
            if let window = NSApplication.shared.keyWindow, window.isVisible, let content = window.contentView,
                live.values.contains(where: { ($0.current as? BrowserModel)?.isPresented(in: content) == true }),
                !window.isMiniaturized, window.attachedSheet == nil, window.makeFirstResponder(nil)
            {
                permissions.showingQuitWarning = true
                return false
            }
            // The user can also quit from the Dock after closing every window.
            let question = NSAlert()
            question.messageText = String(localized: "Quit without saving JavaScript blocks?")
            question.informativeText = String(
                localized: "Some sites may run JavaScript next time. Cancel to keep the temporary blocks.")
            question.addButton(withTitle: String(localized: "Cancel"))
            question.addButton(withTitle: String(localized: "Quit Without Saving"))
            return question.runModal() == .alertSecondButtonReturn
        }

        /// Delays termination until outstanding writes finish and asks before losing temporary blocks.
        ///
        /// After the last decision, Chromium gets a bounded wait to save its profiles and exit, because
        /// launchd stops the engine service as soon as Plume exits.
        ///
        /// - Parameter sender: The quitting application.
        /// - Returns: A request to wait for the asynchronous reply.
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            if termination == nil {
                let confirmed = approvedLoss
                let permitted = Dictionary(
                    uniqueKeysWithValues: directory.others.map { (ObjectIdentifier($0), $0.approvedLoss) })
                termination = Task {
                    guard !directory.busy else {
                        termination = nil
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    let extra = directory.others
                    for profile in extra {
                        await profile.prepareToQuit()
                        if let scripts = profile.scripts,
                            !scripts.unsavedBlocks.isSubset(of: permitted[ObjectIdentifier(profile)] ?? []),
                            !profile.confirmTemporaryBlocks()
                        {
                            termination = nil
                            sender.reply(toApplicationShouldTerminate: false)
                            return
                        }
                    }
                    await scripts?.flush()
                    if let scripts, !scripts.unsavedBlocks.isSubset(of: confirmed), !confirmTemporaryBlocks() {
                        termination = nil
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    await self.prepareToQuit()
                    if permissions.locationError || extra.contains(where: { $0.permissions.locationError }) {
                        let warning = NSAlert()
                        warning.messageText = String(localized: "Location settings unavailable")
                        warning.informativeText = String(
                            localized: "Saved location choices may return next time. Cancel to retry before quitting.")
                        warning.addButton(withTitle: String(localized: "Cancel"))
                        warning.addButton(withTitle: String(localized: "Quit Without Saving"))
                        if warning.runModal() != .alertSecondButtonReturn {
                            permissions.retryLocation()
                            for profile in extra { profile.permissions.retryLocation() }
                            termination = nil
                            sender.reply(toApplicationShouldTerminate: false)
                            return
                        }
                        // The modal run loop may have delivered another navigation.
                        await self.prepareToQuit()
                    }
                    if downloads.unfinished || extra.contains(where: { $0.downloads.unfinished })
                        || temporaryLists.values.contains(where: { $0.unfinished })
                    {
                        let warning = NSAlert()
                        warning.messageText = String(localized: "Stop unfinished downloads?")
                        warning.informativeText = String(
                            localized: "Partial downloads can’t resume after quitting. Saved files stay on disk.")
                        warning.addButton(withTitle: String(localized: "Cancel"))
                        warning.addButton(withTitle: String(localized: "Stop and Quit"))
                        guard warning.runModal() == .alertSecondButtonReturn else {
                            termination = nil
                            sender.reply(toApplicationShouldTerminate: false)
                            return
                        }
                    }
                    // Every quit decision is final. Take all windows offscreen together before
                    // draining work, without closing individual restorable tabs.
                    sender.hide(nil)
                    for list in Array(temporaryLists.values) { finish(list) }
                    while let task = draining.values.first { await task.value }
                    for profile in extra {
                        await profile.downloads.end()
                        await profile.prepareToQuit()
                        await profile.closeForQuit()
                    }
                    await downloads.end()
                    await self.prepareToQuit()
                    await closeForQuit()
                    #if !PLUME_STORE
                        // launchd stops the engine when Plume exits, so let Chromium save its cookies first.
                        await ChromiumEngine.shared.finish()
                        await updates.finish()
                    #endif
                    sender.reply(toApplicationShouldTerminate: true)
                }
            }
            return .terminateLater
        }
    #endif
}

/// The same ordered set of restorable windows for startup and offline backup.
nonisolated struct WindowRegistry {
    /// Unique live windows in their original order.
    private(set) var available: [UUID] = []
    /// Windows to discard even if a live entry uses another spelling.
    private(set) var pendingDeletion = Set<UUID>()

    /// Decodes window identifiers before comparing them with deletion markers.
    ///
    /// - Parameter values: Ordinary window preferences.
    init(_ values: [String]) {
        var seen = Set<UUID>()
        for value in values {
            if value.hasPrefix("-"), let id = UUID(uuidString: String(value.dropFirst())) {
                pendingDeletion.insert(id)
            } else if let id = UUID(uuidString: value), seen.insert(id).inserted {
                available.append(id)
            }
        }
        available.removeAll { pendingDeletion.contains($0) }
    }
}
