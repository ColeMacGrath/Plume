import Foundation
import Observation

/// Manages one window's tabs, retaining live pages only while open.
@Observable final class TabsModel {
    /// The ordered tab list and selected identity.
    private(set) var session = TabSession.initial
    /// The current page, absent when the window contains only closed pins.
    private(set) var current: (any TabContent)?
    /// Whether restoration has completed.
    private(set) var ready = false
    /// Whether storage failed, leaving the window usable in memory.
    private(set) var storageFailed = false
    /// Whether the persisted list may contain tabs the user has since closed.
    private(set) var hasUnsavedChanges = false
    /// Whether a queued write still needs to be checked before quitting.
    var hasPendingWrite: Bool { write != nil }
    /// The currently selected tab.
    var selected: Tab? { session.tabs.first { $0.id == session.selection } }

    /// Whether this ordinary window can hold a temporary picture of a page.
    var allowsPictures: Bool { store != nil }

    private let makePage: (PageRestoration) -> any TabContent
    private let store: (any TabStore)?
    private let delay: Duration
    private var window: UUID?
    private var unreadable = false
    @ObservationIgnored private var pages: [UUID: any TabContent] = [:]
    @ObservationIgnored private var labels: [UUID: PageDecoration] = [:]
    @ObservationIgnored private var pictures: [UUID] = []
    @ObservationIgnored private var sleeping: [UUID: PageRestoration] = [:]
    @ObservationIgnored private var timers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var write: (task: Task<Void, Never>, isRetry: Bool)?

    /// Creates an unloaded tab list with a page factory supplied by the app.
    ///
    /// - Parameters:
    ///   - store: Storage for ordinary tabs. Pass nil for private browsing.
    ///   - delay: How long an inactive page remains live before a sleep check.
    ///   - makePage: Creates a page for a selected destination.
    init(
        store: (any TabStore)?, delay: Duration = .seconds(300), makePage: @escaping (PageRestoration) -> any TabContent
    ) {
        self.store = store
        self.delay = delay
        self.makePage = makePage
    }

    /// Restores only the selected page, leaving background tabs dormant.
    ///
    /// - Parameter id: The window whose tabs should be loaded.
    func restore(_ id: UUID) async {
        guard !ready, window == nil else { return }
        window = id
        do {
            let saved = try await store?.load(id)
            guard !Task.isCancelled, window == id else { return }
            if var saved {
                saved.tabs = saved.tabs.filter(\.pinned) + saved.tabs.filter { !$0.pinned }
                session = saved
            }
        } catch {
            guard !Task.isCancelled, window == id else { return }
            storageFailed = true
            unreadable = true
        }
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-sidebar") {
                populateSidebar(many: CommandLine.arguments.contains("-uitest-many-tabs"))
            }
        #endif
        ready = true
        if let selected { activate(selected) }
    }

    /// Adds an article tab and makes it current.
    func add() {
        guard ready, session.tabs.count < 1000 else { return }
        let tab = Tab()
        session.tabs.append(tab)
        select(tab.id)
    }

    /// Opens a confirmed link beside the original tab and its children.
    ///
    /// - Parameters:
    ///   - address: The destination confirmed in browser controls.
    ///   - source: The selected page offering the link.
    func openChild(_ address: WebAddress, from source: PageNavigation) {
        guard ready, session.tabs.count < 1000, address.url.scheme?.lowercased() == "https",
            current?.navigation === source, let tab = selected
        else { return }
        let root = tab.parent ?? tab.id
        guard let last = session.tabs.lastIndex(where: { $0.id == root || $0.parent == root }) else { return }
        let child = Tab(address: address, parent: root)
        session.tabs.insert(child, at: max(last + 1, pinCount))
        select(child.id)
        current?.navigation.recordInitialVisit = true
    }

    /// Selects the next row in the requested direction, stopping at the ends.
    ///
    /// - Parameter offset: A single step forward or backward.
    func advance(by offset: Int) {
        guard offset == 1 || offset == -1 else { return }
        let index = session.tabs.firstIndex { $0.id == session.selection } ?? (offset > 0 ? -1 : session.tabs.count)
        let next = index + offset
        if session.tabs.indices.contains(next) { select(session.tabs[next].id) }
    }

    /// Brings an existing tab forward, waking it if needed.
    ///
    /// - Parameter id: The identity to display.
    func select(_ id: UUID) {
        guard ready, session.selection != id, let index = session.tabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        current?.navigation.dismissPanels()
        if let previous = session.selection { schedule(previous) }
        timers.removeValue(forKey: id)?.cancel()
        session.tabs[index].state = .open
        session.selection = id
        activate(session.tabs[index])
        save()
    }

    private func activate(_ tab: Tab) {
        if let page = pages[tab.id] {
            current = page
            return
        }
        let id = tab.id
        pictures.removeAll { $0 == id }
        let page = makePage(sleeping.removeValue(forKey: id) ?? PageRestoration(address: tab.address))
        pages[id] = page
        page.navigation.decoration = decoration(for: id)
        page.navigation.onLocation = { [weak self] location in
            guard let self, let index = self.session.tabs.firstIndex(where: { $0.id == id }) else { return }
            let address: WebAddress?
            switch location {
            case .empty: return
            case .local: address = nil
            case .web(let value, _): address = value
            }
            guard self.session.tabs[index].address != address else { return }
            self.session.tabs[index].address = address
            if id != self.session.selection { self.schedule(id) }
            self.save()
        }
        current = page
    }

    /// Retains the current destination after close, or removes that preference.
    func togglePin() {
        guard let selected else { return }
        togglePin(selected.id)
    }

    /// The boundary between pinned and ordinary tabs.
    var pinCount: Int { session.tabs.prefix(while: \.pinned).count }

    /// Returns the individual label for a tab, without observing any other titles.
    ///
    /// - Parameter id: A tab in this window.
    /// - Returns: The label reused across sleep and pin changes.
    func decoration(for id: UUID) -> PageDecoration {
        if let label = labels[id] { return label }
        let label = PageDecoration()
        labels[id] = label
        return label
    }

    /// Pins a destination at the end of the pinned group or returns it to the ordinary list.
    ///
    /// - Parameter id: The tab to move. Unpinning a closed destination removes it.
    func togglePin(_ id: UUID) {
        guard let tab = session.tabs.first(where: { $0.id == id }) else { return }
        if tab.state == .closed {
            remove(id)
            if session.tabs.isEmpty { add() } else { save() }
        } else {
            move(id, before: nil, pinned: !tab.pinned)
        }
    }

    /// Moves a tab within this window, preserving its live page and the current selection.
    ///
    /// - Parameters:
    ///   - id: The tab to move.
    ///   - target: The next tab in the destination group, or nil to append.
    ///   - pinned: Whether the destination is the pinned group.
    func move(_ id: UUID, before target: UUID?, pinned: Bool) {
        guard ready, id != target, let source = session.tabs.firstIndex(where: { $0.id == id }),
            pinned || session.tabs[source].state != .closed
        else { return }
        var rows = session.tabs
        var tab = rows.remove(at: source)
        tab.pinned = pinned
        tab.parent = nil
        let offset: Int
        if let target {
            guard let index = rows.firstIndex(where: { $0.id == target && $0.pinned == pinned }) else { return }
            offset = index
        } else {
            offset = pinned ? rows.prefix(while: \.pinned).count : rows.count
        }
        rows.insert(tab, at: offset)
        guard session.tabs != rows else { return }
        session.tabs = rows
        save()
    }

    private func remove(_ id: UUID) {
        session.tabs.removeAll { $0.id == id }
        labels.removeValue(forKey: id)?.clear()
        for child in session.tabs.indices where session.tabs[child].parent == id {
            session.tabs[child].parent = nil
        }
    }

    /// Toggles the selected page's exemption from automatic sleep.
    func toggleAwake() {
        guard let index = session.tabs.firstIndex(where: { $0.id == session.selection }) else { return }
        session.tabs[index].keepAwake.toggle()
        save()
    }

    /// Replaces a failed page with a fresh load of this tab's last committed destination.
    func retrySelected() {
        guard let tab = selected, let page = pages.removeValue(forKey: tab.id) else { return }
        let draft = page.draft
        page.navigation.onLocation = nil
        page.close()
        activate(tab)
        current?.draft = draft
    }

    /// Closes the selected tab, retaining only a pinned destination.
    func closeSelected() {
        if let id = session.selection { close(id) }
    }

    /// Closes a tab without waking a sleeping page or selecting a background page.
    ///
    /// - Parameter id: A destination in this window.
    func close(_ id: UUID) {
        guard ready, let index = session.tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = session.tabs[index]
        guard tab.state != .closed else { return }
        timers.removeValue(forKey: id)?.cancel()
        pictures.removeAll { $0 == id }
        sleeping[id] = nil
        pages[id]?.navigation.onLocation = nil
        pages.removeValue(forKey: id)?.close()
        if tab.pinned {
            session.tabs[index].state = .closed
        } else {
            remove(id)
        }
        guard session.selection == id else { save(); return }
        current = nil
        session.selection = nil
        if let next = session.tabs.first(where: { $0.state != .closed }) {
            select(next.id)
        } else if session.tabs.isEmpty {
            add()
        } else {
            save()
        }
    }

    /// Reopens the first closed pin when no page remains selected.
    func reopenPin() {
        if let pin = session.tabs.first(where: { $0.state == .closed }) { select(pin.id) }
    }

    #if DEBUG
        private func populateSidebar(many: Bool) {
            let examples = [
                "Mail", "Calendar", "Music", "Maps", "Stays", "Trains", "Winter in the tide pools",
                "How sea stars heal", "December tide tables", "Film scans, roll 12", "Overnight rye",
            ]
            let sites = [
                "mail", "calendar", "music", "maps", "stays", "trains", "tidewater",
                "stars", "tides", "film", "rye",
            ]
            let root = UUID()
            let rows = (0..<(many ? 300 : examples.count)).map { i in
                let domain = sites.indices.contains(i) ? sites[i] : "article\(i)"
                let address = URL(string: "https://\(domain).example").flatMap { WebAddress($0) }
                let row = Tab(
                    id: i == 6 ? root : UUID(), address: address, parent: i == 7 || i == 8 ? root : nil,
                    pinned: i < 6, state: (3...5).contains(i) ? .closed : i == 6 ? .open : .asleep)
                let name = examples.indices.contains(i) ? examples[i] : "Article \(i + 1)"
                decoration(for: row.id).rename(i == 11 ? String(repeating: "A long title ", count: 100) : name)
                return row
            }
            session = TabSession(tabs: rows, selection: root)
        }

        /// The number of scheduled sleep checks visible to tests.
        var scheduledChecks: Int { timers.count }

        /// Waits for the current idle check without starting another one.
        ///
        /// - Parameter id: The background tab under test.
        func waitForIdleCheck(_ id: UUID) async {
            await timers[id]?.value
        }

        /// Creates a tab control preview without opening a page or database.
        ///
        /// - Parameters:
        ///   - long: Whether to show a long domain.
        ///   - failed: Whether to display the storage warning.
        /// - Returns: A preview model.
        static func preview(long: Bool = false, failed: Bool = false) -> TabsModel {
            let model = TabsModel(store: nil) { _ in FakeTabPage() }
            model.ready = true
            model.storageFailed = failed
            if long, let url = URL(string: "https://" + String(repeating: "birds.", count: 30) + "example") {
                model.session.tabs[0].address = WebAddress(url)
            }
            return model
        }
    #endif

    private func schedule(_ id: UUID) {
        timers.removeValue(forKey: id)?.cancel()
        guard let tab = session.tabs.first(where: { $0.id == id }), !tab.keepAwake else { return }
        if #unavailable(macOS 27), tab.address != nil { return }
        timers[id] = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            _ = await self.sleep(id)
            if !Task.isCancelled { self.timers[id] = nil }
        }
    }

    /// Releases an idle page after rechecking selection and identity across suspension.
    ///
    /// - Parameter id: A background tab.
    /// - Returns: Whether its live page was released.
    func sleep(_ id: UUID) async -> Bool {
        guard !Task.isCancelled, id != session.selection, let page = pages[id],
            session.tabs.contains(where: { $0.id == id && !$0.keepAwake }),
            let transfer = await page.prepareForSleep(allowPicture: allowsPictures),
            !Task.isCancelled, id != session.selection, pages[id] === page,
            let index = session.tabs.firstIndex(where: { $0.id == id && !$0.keepAwake }),
            transfer.address == session.tabs[index].address, !page.navigation.isLoading
        else { return false }
        if transfer.picture != nil {
            pictures.append(id)
            if pictures.count > 4 { sleeping[pictures.removeFirst()]?.picture = nil }
        }
        sleeping[id] = transfer
        session.tabs[index].state = .asleep
        pages[id] = nil
        page.navigation.onLocation = nil
        page.close()
        timers.removeValue(forKey: id)?.cancel()
        return true
    }

    private func save(isRetry: Bool = false) {
        guard let store, let window, !unreadable || session.tabs.isEmpty else { return }
        hasUnsavedChanges = true
        let previous = write?.task
        previous?.cancel()
        let task = Task { [weak self, session] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                try await store.save(session, for: window)
                if !Task.isCancelled { self?.storageFailed = false; self?.hasUnsavedChanges = false }
            } catch {
                if !Task.isCancelled { self?.storageFailed = true }
            }
        }
        write = (task, isRetry)
    }

    /// Waits for the latest write, retrying each failed nonempty snapshot at most once.
    func flush() async {
        while let latest = write {
            await latest.task.value
            guard write?.task == latest.task else { continue }
            write = nil
            if !latest.isRetry, hasUnsavedChanges, !session.tabs.isEmpty {
                save(isRetry: true)
            }
        }
    }

    /// Deletes the session for an explicitly closed window.
    func discardWindow() {
        session = TabSession(tabs: [], selection: nil)
        save()
    }

    /// Cancels background work and releases all open and sleeping pages.
    func shutdown() {
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        for page in pages.values {
            page.navigation.onLocation = nil
            page.close()
        }
        pages.removeAll()
        labels.removeAll()
        sleeping.removeAll()
        pictures.removeAll()
        current = nil
        window = nil
        unreadable = false
        ready = false
    }
}
