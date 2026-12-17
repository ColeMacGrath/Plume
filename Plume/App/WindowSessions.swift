import AppKit

/// Coordinates ordinary window identities and waits for local saves before quitting.
final class WindowSessions: NSObject, NSApplicationDelegate {
    private let key: String?
    /// Storage shared by this process's ordinary windows.
    let store: any TabStore
    /// The initial space for ordinary windows in this process.
    let space: SpacesModel
    /// Session choices shared only by windows using the initial space.
    let permissions = SitePanelModel()
    /// Download ownership survives switching or closing the initiating tab.
    let downloads = DownloadsModel()
    private var available: [UUID] = []
    private var pendingDeletion = Set<UUID>()
    private var live: [UUID: TabsModel] = [:]
    private var closing: [UUID: Task<Void, Never>] = [:]
    private var termination: Task<Void, Never>?

    /// Creates a registry containing only opaque window identifiers.
    override convenience init() {
        #if DEBUG
            if let value = UserDefaults.standard.string(forKey: "uitest-session"), let id = UUID(uuidString: value) {
                self.init(
                    key: "testWindows-" + id.uuidString,
                    store: LocalTabStore(location: URL.temporaryDirectory.appending(path: id.uuidString + ".store")))
            } else {
                self.init(key: nil, store: FakeTabStore())
            }
        #else
            self.init(key: "regularWindowIDs", store: LocalTabStore.shared)
        #endif
    }

    /// Creates a registry and retries incomplete deletions before reusing any window identity.
    ///
    /// - Parameters:
    ///   - key: The defaults key for window identities, or nil for an ephemeral registry.
    ///   - store: The database associated with these identities.
    init(key: String?, store: any TabStore) {
        #if DEBUG
            space = SpacesModel(storage: WebKitStorage())
        #else
            space = Self.regularSpace(key: "initialWebsiteProfile")
        #endif
        self.key = key
        self.store = store
        super.init()
        guard let key else { return }
        var seen = Set<UUID>()
        for value in UserDefaults.standard.stringArray(forKey: key) ?? [] {
            if value.hasPrefix("-"), let id = UUID(uuidString: String(value.dropFirst())) {
                pendingDeletion.insert(id)
            } else if let id = UUID(uuidString: value), seen.insert(id).inserted {
                available.append(id)
            }
        }
        available.removeAll { pendingDeletion.contains($0) }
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

    /// Reopens the initial profile or generates a fresh one if its identifier is unusable.
    ///
    /// - Parameter key: The app preference holding the opaque profile identifier.
    /// - Returns: An unopened space. Invalid generated identifiers fall back to memory only.
    static func regularSpace(key: String) -> SpacesModel {
        if let raw = UserDefaults.standard.string(forKey: key), let id = UUID(uuidString: raw),
            let storage = WebKitStorage(identifier: id)
        {
            return SpacesModel(storage: storage)
        }
        let id = UUID()
        guard let storage = WebKitStorage(identifier: id) else { return SpacesModel(storage: WebKitStorage()) }
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return SpacesModel(storage: storage)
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

    /// Retries interrupted writes and prevents a stale list from opening on the next launch.
    func prepareToQuit() async {
        for (id, tabs) in live {
            await tabs.flush()
            if tabs.hasUnsavedChanges {
                pendingDeletion.insert(id)
                remember()
            }
        }
        await finishClosing()
    }

    /// Delays termination until outstanding tab writes have returned.
    ///
    /// - Parameter sender: The quitting application.
    /// - Returns: A request to wait for the asynchronous reply.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if termination == nil {
            termination = Task {
                await self.prepareToQuit()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
}
