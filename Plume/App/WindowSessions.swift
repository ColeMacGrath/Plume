#if os(macOS)
    import AppKit
#endif
import Foundation

/// Coordinates the ordinary windows of one space and waits for local saves before quitting.
///
/// The windows share their pins, history, bookmarks, permissions and downloads. Each keeps its own open tabs.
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

    /// The hardening choices shared by the settings and documents of this registry.
    private(set) var hardening: Hardening?

    /// Connects ordinary services to the app preferences before opening a document.
    /// - Parameter preferences: The shared settings for ordinary browser windows.
    func configurePreferences(_ preferences: SettingsModel) {
        self.preferences = preferences
        space.configureTrackingDefault(preferences.trackingDefault)
        if #available(macOS 26.4, *), hardening == nil {
            let defaults = preferences.hardening(for: space.identifier)
            hardening = defaults
            space.configureHardening(defaults)
        }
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
    private var pinsOnly = Set<UUID>()
    /// Whether saved windows may exist that the list doesn’t name.
    private var isLost = false
    private var recovery: Task<Void, Never>?
    /// Whether the list was gone and storage had no window for it either, so missing pins say nothing.
    private(set) var lostWindows = false
    private var live: [UUID: TabsModel] = [:]
    private var closing: [UUID: Task<Void, Never>] = [:]
    private var termination: Task<Void, Never>?
    private var preservingWindows = false
    /// The closed pins that every window shows, known only while a window is open.
    ///
    /// Without an open window, storage is the only source.
    private var pins: [Tab]?
    /// The saved windows in their order at launch, kept until their pins are known.
    private var sources: [UUID] = []
    private var reading: Task<[Tab], any Error>?
    /// Whether the first saved window has the pins of the whole space.
    ///
    /// Before Plume shared pins, each window kept its own.
    private var sharesPins = false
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
        ///   - websites: Supplies the pages, for a test that must stay offline.
        init(
            testing scripts: ScriptPolicy, key: String? = nil, history: LibraryModel? = nil,
            permissions: SitePanelModel = SitePanelModel(), websites: any WebsiteStorage = WebKitStorage()
        ) {
            self.permissions = permissions
            self.key = key
            store = FakeTabStore()
            space = SpacesModel(storage: websites)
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
                        let value = try await metadata.space(id)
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
        let registry = WindowRegistry(saved: UserDefaults.standard.object(forKey: key))
        available = registry.available
        sharesPins = registry.sharesPins
        pendingDeletion = registry.pendingDeletion
        pinsOnly = registry.pinsOnly.intersection(available)
        isLost = registry.isLost
        for id in pendingDeletion { erase(id) }
        for id in pinsOnly { trim(id) }
    }

    /// Finds the saved windows again when their list is gone from the preferences.
    ///
    /// Storage knows each window and its space, so a lost list never counts as an empty one.
    private func recoverList() async {
        guard isLost else { return }
        let task =
            recovery
            ?? Task { [weak self, windowStore] in
                // Without an answer the list stays marked, and the next use asks again.
                guard let found = try? await windowStore.windows(), let self, isLost else { return }
                let known = pendingDeletion.union(live.keys).union(available).union(closing.keys)
                let rest = found.filter { !known.contains($0) }
                available += rest
                if !sources.isEmpty { sources += rest }
                lostWindows = found.isEmpty
                isLost = false
                remember()
            }
        recovery = task
        await task.value
        if recovery == task { recovery = nil }
    }

    /// Drops the tabs of a window that a person closed while storage didn’t accept the change.
    private func trim(_ id: UUID) {
        closing[id] = Task { [weak self, windowStore] in
            do {
                let pins = try await windowStore.load(id)?.closedPins ?? []
                try await windowStore.save(TabSession(tabs: pins, selection: nil), for: id)
                self?.pinsOnly.remove(id)
                if pins.isEmpty { self?.available.removeAll { $0 == id } }
                self?.remember()
            } catch {
                // The marker stays for the next launch, and until then only the pins can open.
            }
            self?.closing[id] = nil
        }
    }

    /// Deletes the saved tabs of a window that never opens again.
    private func erase(_ id: UUID) {
        pendingDeletion.insert(id)
        closing[id] = Task { [weak self, windowStore] in
            do {
                try await windowStore.save(TabSession(tabs: [], selection: nil), for: id)
                self?.deleted(id)
            } catch {
                // Leave the marker in place for the next launch.
            }
            self?.closing[id] = nil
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
                let details = try await store.space(id)
                return (details.blockedScripts, details.autoplaySites)
            },
            saveAutoplay: { sites in
                if let local = store as? LocalStorage { return try await local.updateAutoplay(sites, in: id) }
                var details = try await store.space(id)
                details.autoplaySites = sites
                try await store.saveSpace(details)
            },
            downloads: downloadTrust(for: id, store: store),
            write: { sites in
                if let local = store as? LocalStorage { return try await local.updateScripts(sites, in: id) }
                var details = try await store.space(id)
                details.blockedScripts = sites
                try await store.saveSpace(details)
            })
    }

    /// Connects one ordinary profile to the sites it lets save files without asking.
    ///
    /// - Parameters:
    ///   - id: The space identity assigned to this window group.
    ///   - store: The local metadata service.
    /// - Returns: Choices that load only when a question or a settings page needs them.
    private static func downloadTrust(for id: UUID, store: any SpaceStore) -> DownloadTrust {
        DownloadTrust(
            read: {
                let details = try await store.space(id)
                return details.downloadSites
            },
            write: { sites in
                if let local = store as? LocalStorage { return try await local.updateDownloads(sites, in: id) }
                var details = try await store.space(id)
                details.downloadSites = sites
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

    /// Repairs the preference that names the first space, before ordinary windows open its website data.
    ///
    /// - Parameters:
    ///   - database: The ordinary database.
    ///   - key: The app preference holding the opaque profile identifier.
    /// - Throws: ``LocalStorage/Failure/invalid`` when the first space is ambiguous, or a storage error. No new space
    ///   may be created then.
    static func confirmSpace(in database: LocalStorage, key: String = "initialWebsiteProfile") async throws {
        let saved = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
        guard let id = try await database.primarySpace(saved: saved), id != saved else { return }
        UserDefaults.standard.set(id.uuidString, forKey: key)
    }

    private func deleted(_ id: UUID) {
        pendingDeletion.remove(id)
        remember()
    }

    /// Waits for all window close writes started before this call, and for a lost list of windows.
    func finishClosing() async {
        await recoverList()
        for operation in Array(closing.values) { await operation.value }
    }

    /// Assigns one saved session to a window, even when macOS omits scene restoration.
    ///
    /// - Parameters:
    ///   - requested: The scene identifier supplied by SwiftUI, if available.
    ///   - tabs: The window's tab list.
    /// - Returns: The identity for ``restore(_:as:fresh:resting:)``.
    func attach(_ requested: UUID?, tabs: TabsModel) -> UUID {
        if let existing = live.first(where: { $0.value === tabs }) { return existing.key }
        let id: UUID
        if let requested {
            id = available.contains(requested) ? requested : UUID()
        } else {
            id = available.first ?? UUID()
        }
        if pins == nil, sources.isEmpty { sources = available }
        available.removeAll { $0 == id }
        live[id] = tabs
        tabs.pinsChanged = { [weak self, weak tabs] in
            guard let self else { return }
            if let tabs { sharePins(of: tabs) }
            pinUpdate?()
        }
        tabs.pinIconChanged = { [weak self, weak tabs] in
            if let tabs { self?.sharePins(of: tabs) }
        }
        remember()
        return id
    }

    /// Loads a window’s tabs and gives it the pins that the other windows of this space show.
    ///
    /// If storage can’t be read, the window keeps its own pins and warns about it.
    ///
    /// - Parameters:
    ///   - tabs: The window’s tab list, already attached.
    ///   - id: The identity from ``attach(_:tabs:)``.
    ///   - fresh: Whether only pins come back.
    ///   - resting: Whether every tab waits until the person opens it.
    func restore(_ tabs: TabsModel, as id: UUID, fresh: Bool = false, resting: Bool = false) async {
        await tabs.restore(id, fresh: fresh || pinsOnly.contains(id), resting: resting) { [weak self] own in
            await self?.join(id, own: own)
        }
        if pinsOnly.contains(id) {
            await tabs.flush()
            if live[id] === tabs, tabs.ready, !tabs.unreadable, !tabs.hasUnsavedChanges {
                pinsOnly.remove(id)
                remember()
            }
        }
        guard pins != nil, !sharesPins else { return }
        // Only a finished write may retire the separate lists of older windows.
        await tabs.flush()
        guard live[id] === tabs, tabs.ready, pins != nil, !tabs.storageFailed, !tabs.hasUnsavedChanges else { return }
        sharesPins = true
        remember()
    }

    /// Finds the pins for a window that is opening.
    private func join(_ id: UUID, own: TabSession?) async -> [Tab]? {
        var found: [Tab]
        do {
            found = try await knownPins(own.map { [id: $0] } ?? [:])
            guard live[id] != nil else { return nil }
            if pins == nil {
                // Windows that opened while storage failed bring the pins they made meanwhile.
                let early = live.values.filter(\.ready)
                if !early.isEmpty {
                    found = try TabSession.merging([TabSession(tabs: found, selection: nil)] + early.map(\.session))
                }
                pins = found
                sources = []
                for window in early { window.showPins(found) }
            }
        } catch {
            // The window keeps its own pins, and the next one that opens tries again.
            return nil
        }
        return pins
    }

    /// Reads the pins of this space, once for all windows that open together.
    ///
    /// - Parameter known: Sessions that a window has already loaded.
    /// - Returns: Closed pins in sidebar order.
    /// - Throws: A storage error, or ``LocalStorage/Failure/invalid`` when older windows have too many pins to join.
    private func knownPins(_ known: [UUID: TabSession] = [:]) async throws -> [Tab] {
        if let pins { return pins }
        await recoverList()
        guard !isLost else { throw LocalStorage.Failure.invalid }
        if let pins { return pins }
        let task =
            reading
            ?? Task { [windowStore, sharesPins, order = sources.isEmpty ? available : sources] in
                var windows: [TabSession] = []
                for id in order {
                    var session = known[id]
                    if session == nil { session = try await windowStore.load(id) }
                    guard let session else { continue }
                    if sharesPins { return session.closedPins }
                    windows.append(session)
                }
                return try TabSession.merging(windows)
            }
        reading = task
        let result = await task.result
        if reading == task { reading = nil }
        // Another window may have finished first, and a person may have changed a pin there.
        return try pins ?? result.get()
    }

    /// Shows a window’s pins in the other windows of this space.
    private func sharePins(of source: TabsModel) {
        guard pins != nil, live.values.contains(where: { $0 === source }) else { return }
        let next = source.sharedPins
        pins = next
        for tabs in live.values where tabs !== source { tabs.showPins(next) }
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
        if !tabs.ready {
            putBack(id)
            remember()
        } else if termination == nil && !preservingWindows {
            // The last window keeps the pins. Older copies could bring a removed one back.
            savePins(tabs, id: id, retiring: live.isEmpty ? available : [])
        }
        tabs.shutdown()
        forgetPins()
    }

    /// Keeps the saved tabs of a window that closed before they were loaded.
    ///
    /// It returns to its place, because the first saved window counts for the pins.
    private func putBack(_ id: UUID) {
        available.insert(id, at: min(sources.firstIndex(of: id) ?? available.count, available.count))
    }

    /// Leaves storage as the only source of pins once every window is closed.
    private func forgetPins() {
        guard live.isEmpty else { return }
        pins = nil
        sources = []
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
            defer { forgetPins() }
            guard tabs.ready else {
                putBack(id)
                remember()
                return tabs.shutdown()
            }
            closing[id] = Task { [weak self] in
                await tabs.flush()
                // The first saved window counts for the pins, so one without room for all of them goes last.
                let hasAll = tabs.unshownPins.isEmpty
                tabs.shutdown()
                guard let self else { return }
                available.insert(id, at: hasAll ? 0 : available.count)
                closing[id] = nil
                remember()
            }
        }
    #endif

    /// Saves what a closed window keeps.
    ///
    /// - Parameters:
    ///   - tabs: The departing window.
    ///   - id: Its identity.
    ///   - copies: Closed windows whose older pins go once this write succeeded.
    /// - Returns: Whether this window keeps the pins of the space once its write succeeds, even if there are none.
    @discardableResult private func savePins(_ tabs: TabsModel, id: UUID, retiring copies: [UUID] = []) -> Bool {
        guard !tabs.unreadable else {
            // Nobody knows what this window holds, so its tabs and its entry stay for a launch that can read them.
            putBack(id)
            remember()
            return false
        }
        let retained = tabs.retainPinsOnClose()
        if retained {
            // Until the write succeeds, the pins of the last good one still count, without the closed tabs.
            pinsOnly.insert(id)
        } else {
            pendingDeletion.insert(id)
            tabs.discardWindow()
        }
        remember()
        let isComplete = pins.map { retained || $0.isEmpty } ?? false
        let copies = isComplete ? copies : []
        closing[id] = Task { [weak self] in
            await tabs.flush()
            guard let self else { return }
            if retained { available.insert(id, at: 0) }
            if !tabs.storageFailed {
                pinsOnly.remove(id)
                retire(copies)
                deleted(id)
            } else {
                remember()
            }
            closing[id] = nil
        }
        return isComplete
    }

    /// Erases closed windows that hold nothing except pins another window has saved.
    private func retire(_ copies: [UUID]) {
        for id in copies where available.contains(id) {
            available.removeAll { $0 == id }
            erase(id)
        }
    }

    /// Closes ordinary pages only after the last opportunity to cancel quit.
    func closeForQuit() async {
        preservingWindows = true
        let copies = available
        var complete: [UUID] = []
        for (id, tabs) in live {
            if tabs.ready {
                if savePins(tabs, id: id) { complete.append(id) }
            } else {
                putBack(id)
            }
            tabs.shutdown()
        }
        live.removeAll()
        forgetPins()
        await finishClosing()
        // Older copies go only after a window has really saved every pin.
        if pendingDeletion.isEmpty, complete.contains(where: { !pinsOnly.contains($0) }) {
            retire(copies)
            await finishClosing()
        }
        confirmQuit()
    }

    private func remember() {
        if let key {
            // The first window counts for the pins of the next launch.
            let open = live.keys.filter { live[$0]?.unshownPins.isEmpty == true }
            let full = live.keys.filter { !open.contains($0) }
            let leaving = pinsOnly.filter { live[$0] == nil && !available.contains($0) }
            let saved = (open + full + leaving + available).filter { !pendingDeletion.contains($0) }
            let marks =
                pendingDeletion.map { "-" + $0.uuidString } + pinsOnly.map(WindowRegistry.marker(pinsOnly:))
                + (sharesPins ? [WindowRegistry.shared] : []) + (isLost ? [WindowRegistry.incomplete] : [])
            UserDefaults.standard.set(saved.map(\.uuidString) + marks, forKey: key)
        }
    }

    /// Returns the pins of this space that may leave the device, avoiding any website load.
    ///
    /// - Returns: The pins in sidebar order, once for all windows.
    /// - Throws: ``SyncIssue/busy`` while a window opens, closes or can’t save, or a storage error.
    func syncedPins() async throws -> [SyncCollection.Pin] {
        await recoverList()
        guard isSettled else { throw SyncIssue.busy }
        let known = try await knownPins()
        guard isSettled else { throw SyncIssue.busy }
        return known.compactMap(Self.destination)
    }

    /// Whether every window of this space is loaded, saved and shows the same pins.
    private var isSettled: Bool {
        !preservingWindows && termination == nil && !isLost && closing.isEmpty && pendingDeletion.isEmpty
            && (live.isEmpty || pins != nil)
            && live.values.allSatisfy { $0.ready && !$0.isPrivate && !$0.storageFailed }
    }

    /// Whether this space remembers closed windows while no window has saved tabs.
    ///
    /// Sync must not take pins that were lost for pins that a person removed.
    func lacksSavedTabs() async throws -> Bool {
        guard !available.isEmpty else { return false }
        for id in Array(live.keys) + available where try await windowStore.load(id) != nil { return false }
        return true
    }

    /// Records that the pins of this space are known, so removing the last one counts again.
    func confirmPins() { lostWindows = false }

    private static func destination(_ pin: Tab) -> SyncCollection.Pin? {
        guard pin.isShared, let url = pin.savedAddress?.url, !WebKitPage.signInAddress(url) else { return nil }
        return SyncCollection.Pin(
            id: pin.id, address: url.absoluteString, customName: pin.customName, artwork: pin.artwork)
    }

    /// Shows received pins in every window of this space.
    ///
    /// Pins that never leave this device stay after the received ones.
    ///
    /// - Parameters:
    ///   - received: The merged pins in sidebar order.
    ///   - previous: What ``syncedPins()`` returned before the exchange.
    /// - Throws: ``SyncIssue/busy`` when something changed meanwhile, ``SyncIssue/invalid`` for an unsafe address,
    ///   or a storage error.
    func receivePins(_ received: [SyncCollection.Pin], replacing previous: [SyncCollection.Pin]) async throws {
        guard try await syncedPins() == previous, !live.values.contains(where: \.draggingRow) else {
            throw SyncIssue.busy
        }
        guard received != previous else { return }
        let known = try await knownPins()
        let own = Dictionary(uniqueKeysWithValues: known.map { ($0.id, $0) })
        let local = known.filter { Self.destination($0) == nil }
        var next = try received.filter { pin in !local.contains { $0.id == pin.id } }.map { pin in
            guard let url = URL(string: pin.address, encodingInvalidCharacters: false), url.scheme == "https",
                let address = WebAddress(url)
            else { throw SyncIssue.invalid }
            var tab = own[pin.id] ?? Tab(id: pin.id, address: address, pinned: true, state: .closed)
            if tab.address != address {
                // The old site’s name and icon say nothing about another one.
                if tab.address?.authority != address.authority { tab.pinTitle = nil }
                tab.pinIcon = nil
                tab.address = address
            }
            tab.customName = pin.customName
            // The same picture may be sharper here.
            tab.artwork = pin.artwork?.preferringDetail(from: tab.artwork)
            return tab
        }
        next += local
        guard next.count <= TabSession.limit else { throw SyncIssue.full }
        try Task.checkCancellation()
        if live.isEmpty {
            try await store(next)
            confirmPins()
            return
        }
        guard isSettled else { throw SyncIssue.busy }
        pins = next
        let windows = Array(live.values)
        for tabs in windows { tabs.showPins(next) }
        for tabs in windows { await tabs.flush() }
        guard isSettled else { throw SyncIssue.busy }
        confirmPins()
    }

    /// Writes the pins of this space while no window is open.
    ///
    /// On iPhone and iPad a closed window keeps its open tabs, so they stay beside the pins.
    private func store(_ pins: [Tab]) async throws {
        var saved: [(id: UUID, session: TabSession)] = []
        for id in available {
            guard var session = try await windowStore.load(id) else { continue }
            if pinsOnly.contains(id) { session = TabSession(tabs: session.closedPins, selection: nil) }
            saved.append((id, session))
        }
        if saved.isEmpty { saved = [(available.first ?? UUID(), TabSession(tabs: [], selection: nil))] }
        for (id, session) in saved {
            let (next, left) = session.mirroring(pins)
            guard left.isEmpty else { throw SyncIssue.full }
            guard isSettled, live.isEmpty else { throw SyncIssue.busy }
            // A window at its image limit would discard the same detail on every sync.
            guard next != session, SavedTabs(next, includingIcons: true) != SavedTabs(session, includingIcons: true)
            else { continue }
            try await windowStore.save(next, for: id)
            guard isSettled, live.isEmpty else { throw SyncIssue.busy }
            if next.tabs.isEmpty {
                available.removeAll { $0 == id }
            } else if !available.contains(id) {
                available.append(id)
            }
        }
        sharesPins = true
        remember()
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
            // A closed tab must not return, and neither may its pins disappear with it.
            if tabs.sharedPins.isEmpty { pendingDeletion.insert(id) } else { pinsOnly.insert(id) }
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
        forgetPins()
        permissions.endLocationSessions()
        await permissions.flushLocation()
        await downloads.end()
        guard await downloads.clear() else { throw LocalStorage.Failure.invalid }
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
    /// The entry that says the first window has the pins of the whole space.
    ///
    /// An older version of Plume ignores and drops it. The windows then join their pins again.
    static let shared = "shared-pins"
    /// The entry that says saved windows may be missing from this list.
    static let incomplete = "incomplete"
    private static let trimmed = "pins:"

    /// Whether the first window has the pins of the whole space.
    private(set) var sharesPins = false
    /// Unique live windows in their original order.
    private(set) var available: [UUID] = []
    /// Windows to discard even if a live entry uses another spelling.
    private(set) var pendingDeletion = Set<UUID>()
    /// Windows that closed while their last write failed.
    ///
    /// Only their pins may come back.
    private(set) var pinsOnly = Set<UUID>()
    /// Whether the list is gone, damaged or unfinished, which doesn’t mean that there are no saved windows.
    private(set) var isLost = false

    /// Decodes a saved preference of any type.
    ///
    /// - Parameter saved: What the preferences hold under the name of this list.
    init(saved: Any?) {
        self.init(saved as? [String] ?? [])
        // A finished list says at least that the windows share their pins, or names a window.
        if !sharesPins, available.isEmpty, pendingDeletion.isEmpty { isLost = true }
    }

    /// The entry for a window that may only bring back its pins.
    ///
    /// - Parameter id: The window.
    /// - Returns: A marker that an older version of Plume ignores.
    static func marker(pinsOnly id: UUID) -> String { trimmed + id.uuidString }

    /// Decodes window identifiers before comparing them with deletion markers.
    ///
    /// - Parameter values: Ordinary window preferences.
    init(_ values: [String]) {
        var seen = Set<UUID>()
        for value in values {
            if value == Self.shared {
                sharesPins = true
            } else if value == Self.incomplete {
                isLost = true
            } else if value.hasPrefix(Self.trimmed), let id = UUID(uuidString: String(value.dropFirst(5))) {
                pinsOnly.insert(id)
            } else if value.hasPrefix("-"), let id = UUID(uuidString: String(value.dropFirst())) {
                pendingDeletion.insert(id)
            } else if let id = UUID(uuidString: value), seen.insert(id).inserted {
                available.append(id)
            }
        }
        available.removeAll { pendingDeletion.contains($0) }
    }
}
