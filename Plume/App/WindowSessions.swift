import AppKit

/// Coordinates ordinary window identities and waits for local saves before quitting.
final class WindowSessions: NSObject, NSApplicationDelegate {
    /// Whether startup could not recover an interrupted import.
    static var recoveryFailed = false
    /// Whether both preferences were already present before startup.
    static var registrationPersisted = false
    private let key: String?
    /// Storage shared by this process's ordinary windows.
    let store: any TabStore
    /// The initial space for ordinary windows in this process.
    let space: SpacesModel
    /// Session choices shared only by windows using the initial space.
    let permissions: SitePanelModel
    /// Website script restrictions for ordinary tabs, absent on storage failure.
    let scripts: ScriptPolicy?
    /// Completed visits for the ordinary Release profile only.
    let history: LibraryModel?
    /// Download ownership survives switching or closing the initiating tab.
    let downloads = DownloadsModel()
    private var available: [UUID] = []
    private var pendingDeletion = Set<UUID>()
    private var live: [UUID: TabsModel] = [:]
    private var closing: [UUID: Task<Void, Never>] = [:]
    private var termination: Task<Void, Never>?
    private var approvedLoss = Set<String>()

    #if DEBUG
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
            self.scripts = scripts
            self.history = history
            super.init()
        }
    #endif

    /// Creates a registry containing only opaque window identifiers.
    override convenience init() {
        #if DEBUG
            if let value = UserDefaults.standard.string(forKey: "uitest-session"), let id = UUID(uuidString: value) {
                self.init(
                    key: "testWindows-" + id.uuidString,
                    store: LocalTabStore(
                        location: URL.temporaryDirectory.appending(path: id.uuidString + ".store"),
                        keys: WindowTestKeys()))
            } else {
                self.init(key: nil, store: FakeTabStore())
            }
        #else
            if Self.recoveryFailed {
                let unavailable = LocalStorage(
                    keys: LocalStorage.storageKeys,
                    open: { throw LocalStorage.Failure.invalid },
                    verifyOwner: { _, _ in throw LocalStorage.Failure.invalid })
                self.init(key: nil, store: unavailable, initial: SpacesModel(storage: WebKitStorage()))
                return
            }
            let initial = Self.regularSpace(key: "initialWebsiteProfile")
            let database = LocalStorage(initialSpace: initial.identifier, acknowledge: Self.registrationPersisted)
            self.init(key: "regularWindowIDs", store: database, initial: initial)
        #endif
    }

    /// Creates a registry and retries incomplete deletions before reusing any window identity.
    ///
    /// - Parameters:
    ///   - key: The defaults key for window identities, or nil for an ephemeral registry.
    ///   - store: The database associated with these identities.
    ///   - initial: The website profile registered with this database.
    init(key: String?, store: any TabStore, initial: SpacesModel? = nil) {
        #if DEBUG
            space = SpacesModel(storage: WebKitStorage())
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
            } else {
                scripts = ScriptPolicy()
            }
        #else
            space = initial ?? Self.regularSpace(key: "initialWebsiteProfile")
            history = (store as? any LibraryStore).flatMap { LibraryModel(space: initial?.identifier, store: $0) }
            if let id = space.identifier, let metadata = store as? any SpaceStore {
                permissions = SitePanelModel(space: id, store: LocalLocationStore(space: id))
                scripts = Self.scriptPolicy(for: id, store: metadata)
            } else {
                permissions = SitePanelModel()
                scripts = nil
            }
        #endif
        self.key = key
        self.store = store
        super.init()
        guard let key else { return }
        let registry = WindowRegistry(UserDefaults.standard.stringArray(forKey: key) ?? [])
        available = registry.available
        pendingDeletion = registry.pendingDeletion
        for id in pendingDeletion {
            closing[id] = Task { [weak self] in
                do {
                    try await store.save(TabSession(tabs: [], selection: nil), for: id)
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
            read: {
                guard let details = try await store.spaces().first(where: { $0.id == id }) else {
                    throw LocalStorage.Failure.invalid
                }
                return details.blockedScripts
            },
            write: { sites in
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

    /// Waits for all deletions started before this call.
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
        remember()
        return id
    }

    /// Removes a closed window's records, preserving windows that are quitting together.
    ///
    /// - Parameter tabs: The departing window.
    func detach(_ tabs: TabsModel) {
        guard let id = live.first(where: { $0.value === tabs })?.key else { return }
        live[id] = nil
        if termination == nil {
            pendingDeletion.insert(id)
            remember()
            tabs.discardWindow()
            closing[id] = Task { [weak self] in
                await tabs.flush()
                if !tabs.storageFailed { self?.deleted(id) }
                self?.closing[id] = nil
            }
        }
        tabs.shutdown()
    }

    private func remember() {
        if let key {
            let saved = (Array(live.keys) + available).filter { !pendingDeletion.contains($0) }.map(\.uuidString)
            let removed = pendingDeletion.map { "-" + $0.uuidString }
            UserDefaults.standard.set(saved + removed, forKey: key)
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
        for (id, tabs) in live where tabs.hasUnsavedChanges {
            pendingDeletion.insert(id)
        }
        remember()
        permissions.endLocationSessions()
    }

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
    /// - Parameter sender: The quitting application.
    /// - Returns: A request to wait for the asynchronous reply.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if termination == nil {
            let confirmed = approvedLoss
            termination = Task {
                await scripts?.flush()
                if let scripts, !scripts.unsavedBlocks.isSubset(of: confirmed), !confirmTemporaryBlocks() {
                    termination = nil
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                await self.prepareToQuit()
                if permissions.locationError {
                    let warning = NSAlert()
                    warning.messageText = String(localized: "Location settings unavailable")
                    warning.informativeText = String(
                        localized: "Saved location choices may return next time. Cancel to retry before quitting.")
                    warning.addButton(withTitle: String(localized: "Cancel"))
                    warning.addButton(withTitle: String(localized: "Quit Without Saving"))
                    if warning.runModal() != .alertSecondButtonReturn {
                        permissions.retryLocation()
                        termination = nil
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    // The modal run loop may have delivered another navigation.
                    await self.prepareToQuit()
                }
                confirmQuit()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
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
