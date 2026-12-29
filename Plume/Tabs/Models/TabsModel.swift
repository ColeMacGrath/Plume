import CoreGraphics
import Foundation
import Observation

/// Manages one window's tabs, retaining live pages only while open.
@Observable final class TabsModel {
    /// The ordered tab list and selected identity.
    private(set) var session = TabSession.initial
    @ObservationIgnored private var iconWrites: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var loadingPictures: Task<Void, Never>?
    #if os(macOS)
        @ObservationIgnored private var settingsPages: [UUID: ExtensionOptions] = [:]
    #endif

    @ObservationIgnored private var files: [UUID: LocalHTMLPage] = [:]

    /// The isolated file in the active tab, if any.
    var localPage: LocalHTMLPage? {
        guard let id = session.selection else { return nil }
        return files[id]
    }

    /// Adds one system-opened file to this ordinary window.
    ///
    /// - Parameters:
    ///   - file: A local HTML document supplied by the system.
    ///   - proxy: Optional proxy bridge so embedded HTTPS assets obey global and space kill-switch rules.
    ///   - open: Routes a direct link from the selected file.
    /// - Returns: Whether the new tab became active.
    func openFile(_ file: LocalHTML, proxy: WebKitProxyBridge? = nil, open: @escaping (URL) -> Void) -> Bool {
        guard ready, !isPrivate, session.tabs.count < 1000 else { return false }
        let tab = Tab(localFile: true)
        let id = tab.id
        files[id] = LocalHTMLPage(file: file, proxy: proxy) { [weak self] url in
            if self?.session.selection == id { open(url) }
        }
        decoration(for: id).rename(file.url.lastPathComponent)
        session.tabs.append(tab)
        select(id)
        guard session.selection == id else {
            remove([id])
            return false
        }
        return true
    }

    #if !PLUME_STORE
        @ObservationIgnored private var panels: [UUID: ChromePanel] = [:]
        /// Supplies the space whose copy of a Chrome extension opens in this window.
        ///
        /// Nil for private windows.
        @ObservationIgnored var extensionSpace: (() -> (id: UUID, storage: WebKitStorage)?)?

        /// The Chrome extension page in the active tab, if any.
        var extensionPage: ChromePanel? {
            guard let id = session.selection else { return nil }
            return panels[id]
        }
    #endif

    #if os(macOS)
        /// Whether the selected tab shows an extension’s settings instead of a page.
        var addonPage: Bool {
            #if PLUME_STORE
                settingsPage != nil
            #else
                extensionPage != nil || settingsPage != nil
            #endif
        }

        /// The selected provider document, never a browsing or preview source.
        var settingsPage: ExtensionOptions? {
            guard let id = session.selection else { return nil }
            return settingsPages[id]
        }

        /// Looks up an existing provider document without changing the selected tab.
        ///
        /// - Parameter addon: The requested provider in this space.
        /// - Returns: The existing isolated settings document, if one is open.
        func settings(_ addon: BrowserAddon) -> ExtensionOptions? {
            guard let tab = session.tabs.first(where: { $0.settings == addon }) else { return nil }
            return settingsPages[tab.id]
        }

        /// Selects a provider’s existing settings without reloading its edits.
        ///
        /// - Parameter addon: The requested provider in this space.
        /// - Returns: True if an existing settings tab became current.
        func selectSettings(_ addon: BrowserAddon) -> Bool {
            guard let tab = session.tabs.first(where: { $0.settings == addon }) else { return false }
            select(tab.id)
            return session.selection == tab.id
        }

        /// Adds a provider document to this ordinary window without giving it a web destination.
        ///
        /// - Parameters:
        ///   - addon: The provider named by the trusted controls.
        ///   - page: The verified options view for this window’s space.
        /// - Returns: True if the new tab became current.
        func openSettings(_ addon: BrowserAddon, page: ExtensionOptions) -> Bool {
            guard !isPrivate, ready, !page.unavailable, session.tabs.count < 1000,
                !session.tabs.contains(where: { $0.settings == addon })
            else { return false }
            let tab = Tab(settings: addon)
            settingsPages[tab.id] = page
            page.onRetire = { [weak self] in self?.close(tab.id) }
            decoration(for: tab.id).rename(addon.name)
            session.tabs.append(tab)
            select(tab.id)
            guard session.selection == tab.id else {
                settingsPages[tab.id] = nil
                remove([tab.id])
                return false
            }
            return true
        }
    #endif

    /// The selected website, absent for start and temporary tabs or when only closed pins remain.
    private(set) var current: (any TabContent)?
    private struct Caller {
        weak var page: PageNavigation?
    }
    private var callers: [UUID: Caller] = [:]

    /// This window's approved calls in tab order, including those in background tabs.
    var calls: [PageNavigation] {
        callers.isEmpty ? [] : session.tabs.compactMap { call(in: $0.id) }
    }

    /// Finds the approved call of one tab.
    ///
    /// - Parameter id: A window-local tab identifier.
    /// - Returns: The calling document or nil when the tab has no call.
    func call(in id: UUID) -> PageNavigation? {
        guard let page = callers[id]?.page, page.hasCall else { return nil }
        return page
    }

    @ObservationIgnored private var recent = RecentOrder()

    /// Open tabs in switcher order, calculated only when starting a cycle.
    var recentTabs: [Tab] { recent.ordered(session) }

    /// Reads an existing document identity without waking the tab.
    ///
    /// - Parameter id: A window-local tab identifier.
    /// - Returns: The current document identity or nil for a dormant or closed tab.
    func document(_ id: UUID) -> UUID? { pages[id]?.navigation.searchIdentity }

    /// Searches existing web documents with at most four evaluations outstanding.
    ///
    /// - Parameter phrase: Local command text.
    /// - Returns: Matching tabs in sidebar order. Cancelled searches return no matches.
    func containing(_ phrase: String) async -> [Tab] {
        guard !Task.isCancelled, !phrase.isEmpty, phrase.utf8.count <= 512 else { return [] }
        let candidates = session.tabs.filter { $0.state == .open && pages[$0.id]?.navigation.containsText != nil }
        let documents = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, document($0.id)) })
        let matches = await withTaskGroup(of: UUID?.self, returning: Set<UUID>.self) { group in
            var found = Set<UUID>()
            var source = candidates.makeIterator()
            for _ in 0..<4 {
                guard let candidate = source.next() else { break }
                group.addTask { await self.match(candidate, phrase: phrase) }
            }
            while let result = await group.next() {
                if Task.isCancelled { group.cancelAll(); break }
                if let result { found.insert(result) }
                if let candidate = source.next() {
                    group.addTask { await self.match(candidate, phrase: phrase) }
                }
            }
            return found
        }
        guard !Task.isCancelled else { return [] }
        return session.tabs.filter {
            guard matches.contains($0.id), $0.state == .open, let token = document($0.id) else { return false }
            return documents[$0.id] == token
        }
    }

    private func match(_ tab: Tab, phrase: String) async -> UUID? {
        guard !Task.isCancelled, let page = pages[tab.id], let search = page.navigation.containsText,
            await search(phrase), !Task.isCancelled, pages[tab.id] === page
        else { return nil }
        return tab.id
    }

    /// Each split is indexed by its members and lives only in this window.
    private(set) var groups: [UUID: TabGroup] = [:]

    private var activeGroup: TabGroup? { session.selection.flatMap { groups[$0] } }

    /// The visible pair, absent for a single tab or a split waiting for a partner.
    var pair: TabPair? { activeGroup?.pair }

    /// The side already occupied in the visible unfinished split.
    var reservedLeft: Bool? { pair == nil ? activeGroup?.anchorLeft : nil }

    /// Whether this window is showing a split or waiting for another tab.
    var grouped: Bool { activeGroup != nil }

    /// Whether the active document can start a split.
    var canStartGroup: Bool { ready && !grouped && current != nil }

    /// Resolves the side of a sidebar row even while a different group is visible.
    ///
    /// - Parameter id: A local tab.
    /// - Returns: True for the left, false for the right, or nil outside a group.
    func leftSide(of id: UUID) -> Bool? {
        guard let group = groups[id] else { return nil }
        return group.anchor == id ? group.anchorLeft : !group.anchorLeft
    }

    private func storeGroup(_ group: TabGroup) {
        groups[group.anchor] = group
        if let partner = group.partner { groups[partner] = group }
    }

    /// Reverses a group without changing the selected document or pin order.
    ///
    /// - Parameter member: A member of the intended group, or nil for the active group.
    func swapSides(of member: UUID? = nil) {
        guard let id = member ?? session.selection, var group = groups[id] else { return }
        group.anchorLeft.toggle()
        storeGroup(group)
    }

    /// Opens the selected page on its own side and leaves the other side empty.
    func beginSplit() {
        guard canStartGroup, let id = session.selection else { return }
        _ = reserve(id, left: true)
    }

    /// Whether a dragged tab can land on the page area: over a website, or on the start page that it replaces.
    var acceptsPage: Bool {
        ready && (current != nil || usesStartPage && selected.map(isEmptyStart) != false)
    }

    /// Whether a start page can hold the other half until a person chooses its site.
    ///
    /// A Mac window has its own empty half for that.
    private func isWaiting(_ id: UUID) -> Bool {
        #if os(iOS)
            usesStartPage && session.tabs.first { $0.id == id }.map(isEmptyStart) == true
        #else
            false
        #endif
    }

    private func eligible(_ id: UUID) -> Bool {
        guard let tab = session.tabs.first(where: { $0.id == id }) else { return false }
        return !tab.transient && (tab.address != nil || pages[id] != nil || sleeping[id] != nil)
    }

    /// Whether a pin that already stands in a split can open its site a second time.
    ///
    /// - Parameter id: A tab in this window.
    /// - Returns: False outside a split, for ordinary tabs, and once the window is full.
    func canRepeat(_ id: UUID) -> Bool {
        guard ready, groups[id] != nil, session.tabs.count < 1000,
            let tab = session.tabs.first(where: { $0.id == id }), tab.pinned, !tab.transient
        else { return false }
        return tab.savedAddress?.url.scheme?.lowercased() == "https"
    }

    /// Adds an ordinary tab with the saved address of a pin, without showing it.
    ///
    /// The pin keeps its own page, so both can stand beside each other.
    ///
    /// - Parameter id: A pin that already stands in a split.
    /// - Returns: The new tab, or nil when the pin can’t open twice.
    func repeatPin(_ id: UUID) -> UUID? {
        guard canRepeat(id), let address = session.tabs.first(where: { $0.id == id })?.savedAddress else { return nil }
        let copy = Tab(address: address, state: .asleep)
        session.tabs.append(copy)
        pendingVisits.insert(copy.id)
        return copy.id
    }

    /// Forgets a repeated pin that found no place.
    ///
    /// - Parameter id: The tab from ``repeatPin(_:)``.
    private func discard(_ id: UUID) {
        guard pages[id] == nil else { return }
        pendingVisits.remove(id)
        remove([id])
    }

    /// Opens a row of the sidebar.
    ///
    /// The pin that already fills one side of a waiting split opens its site again on the free side.
    ///
    /// - Parameter id: The chosen row.
    func choose(_ id: UUID) {
        guard id == session.selection, let group = groups[id], group.partner == nil, let copy = repeatPin(id) else {
            return select(id)
        }
        if !join(copy, to: id) { discard(copy) }
    }

    private func reserve(_ id: UUID, left: Bool) -> Bool {
        guard ready, groups[id] == nil, eligible(id) else { return false }
        select(id)
        guard session.selection == id, let current else { return false }
        splitDivider = nil
        storeGroup(TabGroup(anchor: id, anchorLeft: left))
        current.navigation.paired = true
        return true
    }

    /// Joins a free row to a single page or an unfinished group by explicit drop.
    ///
    /// - Parameters:
    ///   - source: The new partner in this window.
    ///   - target: An ordinary tab or the occupied row of an incomplete split.
    ///   - onLeft: The chosen side of a canvas drop, or nil to fill the empty sidebar slot.
    /// - Returns: Whether the two pages were grouped and the dragged tab activated.
    @discardableResult
    func join(_ source: UUID, to target: UUID, onLeft: Bool? = nil) -> Bool {
        let waits = isWaiting(target)
        guard ready, source != target, groups[source] == nil, groups[target]?.partner == nil,
            eligible(source), waits || eligible(target)
        else { return false }
        var group = groups[target] ?? TabGroup(anchor: target, anchorLeft: true)
        if let onLeft { group.anchorLeft = !onLeft }
        group.partner = source
        let previous = groups[target]
        storeGroup(group)
        if session.selection == source {
            current?.navigation.paired = true
            showCompanion(for: source)
            save()
        } else {
            select(source)
        }
        guard session.selection == source, current != nil, waits || companion != nil else {
            groups[source] = nil
            groups[target] = previous
            return false
        }
        return true
    }

    /// Whether a tab can stand beside another one.
    ///
    /// - Parameters:
    ///   - source: The tab that moves.
    ///   - target: The tab that it joins, or nil for any.
    /// - Returns: False for a tab of a split, a local file and an empty tab.
    func canPair(_ source: UUID, with target: UUID? = nil) -> Bool {
        guard ready, groups[source] == nil, eligible(source) else { return false }
        guard let target else { return true }
        return source != target && groups[target]?.partner == nil && (isWaiting(target) || eligible(target))
    }

    /// Visible block frames, collected only during a local drag.
    @ObservationIgnored var rowFrames: [UUID: CGRect] = [:]
    /// Whether pins stand beside each other, so a drop goes before or after one from its sides.
    @ObservationIgnored var tiled = false
    /// Where the sidebar ends in the window, and a dragged tab reaches the page.
    @ObservationIgnored var sidebarEdge = Theme.sidebar
    /// Whether the sidebar needs to report row geometry.
    private(set) var draggingRow = false
    /// The current insertion edge or pairing target.
    private(set) var rowDrop: SidebarDrop?

    /// Builds one block per single tab or group, with pins retaining priority.
    var blocks: [SidebarBlock] {
        let tabs = session.tabs
        let positions = groups.isEmpty ? [:] : Dictionary(uniqueKeysWithValues: tabs.indices.map { (tabs[$0].id, $0) })
        return tabs.indices.compactMap { index in
            let id = tabs[index].id
            let group = groups[id]
            let other = group?.pair?.other(id).flatMap { positions[$0] }
            if let other, other < index { return nil }
            return SidebarBlock(index: index, id: id, other: other, group: group)
        }
    }

    /// Whether a destination is a tile with others on its sides.
    ///
    /// - Parameter id: A tab in this window.
    /// - Returns: False in the rail, for ordinary tabs, and for pins that need a line of their own.
    private func standsBeside(_ id: UUID) -> Bool {
        tiled && groups[id] == nil && call(in: id) == nil
            && session.tabs.first { $0.id == id }?.pinned == true
    }

    private func sidebarDrop(_ id: UUID, at point: CGPoint) -> SidebarDrop? {
        guard let (target, frame) = rowFrames.first(where: { $0.value.contains(point) }),
            id != target, groups[id] == nil
        else { return nil }
        let fraction =
            standsBeside(target) ? (point.x - frame.minX) / frame.width : (point.y - frame.minY) / frame.height
        if fraction < 0.24 { return SidebarDrop(target: target, zone: .before) }
        if fraction > 0.76 && groups[target] == nil { return SidebarDrop(target: target, zone: .after) }
        guard groups[target]?.partner == nil else { return nil }
        return SidebarDrop(target: target, zone: .join)
    }

    /// Marks possible destinations without opening tabs while a pointer moves.
    ///
    /// - Parameters:
    ///   - tab: The source row.
    ///   - point: The pointer in window coordinates.
    func dragRow(_ tab: Tab, at point: CGPoint) {
        if !draggingRow { draggingRow = true }
        let drop = sidebarDrop(tab.id, at: point)
        if rowDrop != drop { rowDrop = drop }
        guideSplit(tab, at: drop == nil && point.x > sidebarEdge ? point : nil)
    }

    /// Commits a single local placement using the current layout.
    ///
    /// - Parameters:
    ///   - id: The source identity.
    ///   - point: The final pointer position.
    /// - Returns: Whether the drop changed a group or the tab order.
    func dropRow(_ id: UUID, at point: CGPoint) -> Bool {
        guard draggingRow, lifted?.id == id else { return false }
        defer { endRowDrag(id) }
        guard let drop = sidebarDrop(id, at: point) else { return finishSplit(id, at: point) }
        if drop.zone == .join { return join(id, to: drop.target) }
        guard let index = session.tabs.firstIndex(where: { $0.id == drop.target }) else { return false }
        let pinned = session.tabs[index].pinned
        let next = index + (drop.zone == .after ? 1 : 0)
        let target = next < session.tabs.count && session.tabs[next].pinned == pinned ? session.tabs[next].id : nil
        return move(id, before: target, pinned: pinned)
    }

    /// Discards all local targets when the source disappears or the gesture ends.
    ///
    /// - Parameter id: The tab whose gesture ended.
    func endRowDrag(_ id: UUID) {
        guard lifted?.id == id else { return }
        rowFrames.removeAll(keepingCapacity: true)
        draggingRow = false
        rowDrop = nil
        landing = nil
        if lifted?.target == nil { lifted = nil }
    }

    /// The local document drop target in this window’s coordinates.
    @ObservationIgnored var splitTarget: CGRect = .null {
        didSet { if splitTarget.isEmpty { landing = nil } }
    }
    /// The native split boundary in window coordinates, read only during placement.
    @ObservationIgnored var splitDivider: CGFloat?

    private var divider: CGFloat? {
        guard reservedLeft != nil, let splitDivider, splitDivider > splitTarget.minX, splitDivider < splitTarget.maxX
        else { return nil }
        return splitDivider
    }

    /// The lifted row, read only by the drag overlay.
    var lifted: LiftedTab?
    /// The reversible proposal for a split, observed only by the document guide.
    private(set) var landing: SplitLanding?

    /// Updates the proposed side without selecting or waking either tab.
    ///
    /// - Parameters:
    ///   - tab: The dragged row in this window.
    ///   - point: The current window position, or nil on cancellation.
    func guideSplit(_ tab: Tab, at point: CGPoint?) {
        guard let point, acceptsPage, pair == nil, groups[tab.id] == nil || canRepeat(tab.id), !tab.transient,
            tab.address != nil || pages[tab.id] != nil
        else {
            if landing?.source == tab.id { landing = nil }
            return
        }
        let proposal = SplitLanding(
            source: tab.id, base: session.selection, point: point, frame: splitTarget, divider: divider)
        guard
            proposal?.source != landing?.source || proposal?.base != landing?.base
                || proposal?.leading != landing?.leading
        else { return }
        landing = proposal
    }

    /// Ends the drag, rechecking the window, selection and final position before opening either side.
    ///
    /// - Parameters:
    ///   - id: The dragged tab.
    ///   - point: The release position in this window.
    /// - Returns: Whether the window accepted the placement.
    func finishSplit(_ id: UUID, at point: CGPoint) -> Bool {
        defer { landing = nil }
        guard let landing, landing.source == id, landing.base == session.selection, pair == nil,
            groups[id] == nil || canRepeat(id),
            let drop = SplitLanding(
                source: id, base: landing.base, point: point, frame: splitTarget, divider: divider)
        else { return false }
        let frame = splitTarget
        let boundary = divider ?? frame.midX
        let copy = repeatPin(id)
        let source = copy ?? id
        let accepted =
            if grouped, let base = landing.base {
                join(source, to: base, onLeft: drop.leading)
            } else {
                reserve(source, left: drop.leading)
            }
        if !accepted, let copy { discard(copy) }
        if accepted, lifted?.id == id {
            lifted?.target = CGRect(
                x: drop.leading ? frame.minX : boundary, y: frame.minY,
                width: drop.leading ? boundary - frame.minX : frame.maxX - boundary, height: frame.height)
        }
        return accepted
    }

    /// Follows the page on screen from its address to one side of the window.
    ///
    /// - Parameter point: The pointer in window coordinates.
    func dragPage(to point: CGPoint) {
        guard let tab = selected, pair == nil, groups[tab.id] == nil || canRepeat(tab.id) else { return }
        lifted = LiftedTab(id: tab.id, caption: caption(for: tab), site: tab.address?.authority, point: point)
        guideSplit(tab, at: point.x > sidebarEdge ? point : nil)
    }

    /// Ends that drag on the side under the pointer.
    ///
    /// - Parameter point: The pointer in window coordinates, or nil after a cancelled drag.
    /// - Returns: Whether the page took a side.
    @discardableResult func dropPage(at point: CGPoint?) -> Bool {
        guard let id = lifted?.id, id == session.selection else { return false }
        defer { endRowDrag(id) }
        return point.map { finishSplit(id, at: $0) } ?? false
    }

    /// The other visible document, absent when reading one page.
    var companion: (any TabContent)? {
        guard let pair, let id = session.selection, let opposite = pair.other(id) else { return nil }
        return pages[opposite]
    }

    /// Pairs a specific tab with the active document after an explicit choice.
    ///
    /// - Parameters:
    ///   - id: The tab to add.
    ///   - leading: Whether to place the added tab on the left of a new group.
    func split(with id: UUID, leading: Bool = false) {
        guard let target = session.selection else { return }
        let fresh = !grouped
        if join(id, to: target), fresh && leading { swapSides() }
    }

    /// Leaves the active group and retains both pages as separate tabs.
    func separate() {
        if let id = session.selection { ungroup(id) }
    }

    /// Separates one group without selecting it or waking any background pages.
    ///
    /// - Parameter id: Either tab in the group.
    func ungroup(_ id: UUID) {
        guard let group = groups[id] else { return }
        groups[group.anchor] = nil
        if let partner = group.partner { groups[partner] = nil }
        for member in [group.anchor, group.partner].compactMap({ $0 }) {
            pages[member]?.navigation.paired = false
            if member != session.selection { schedule(member) }
        }
    }

    #if os(iOS)
        /// The live page of a tab, without waking one that sleeps.
        ///
        /// - Parameter id: A tab in this window.
        /// - Returns: Nil for a sleeping, closed or empty tab.
        func livePage(_ id: UUID) -> (any TabContent)? { pages[id] }

        /// Shows the change when a page itself opens a new tab, such as with a new-window link.
        ///
        /// The receiver runs the change it is given at once and exactly one time.
        @ObservationIgnored var transition: ((() -> Void) -> Void)?
    #endif

    /// Whether an observer currently keeps this specific page awake.
    ///
    /// - Parameter id: A tab in this window.
    /// - Returns: True only for a live observer.
    func watching(_ id: UUID) -> Bool { pages[id]?.navigation.alertsActive == true }

    /// Resolves a sidebar hover in the window that owns the row.
    ///
    /// - Parameter id: The row still under the pointer after a short pause.
    /// - Returns: An ordinary background destination, or nil for protected, missing or already visible pages.
    func hoverTab(_ id: UUID) -> Tab? {
        guard ready, !isPrivate, id != session.selection, pair?.other(id) == nil, !draggingRow,
            let tab = session.tabs.first(where: { $0.id == id }), !tab.transient, tab.address != nil
        else { return nil }
        return tab
    }

    @ObservationIgnored private var capturing = false
    @ObservationIgnored private var waitingForPicture: [CheckedContinuation<Void, Never>] = []

    /// Identifies a live ordinary document while a card can request a picture.
    ///
    /// - Parameter tab: The current tab snapshot in this window.
    /// - Returns: A document identity, or nil for a missing, protected or stale tab.
    func pictureToken(_ tab: Tab) -> UUID? {
        guard allowsPictures, ready, tab.state == .open, !tab.transient, let page = pages[tab.id],
            page.draft.isEmpty, case .web(let address, true) = page.navigation.location, address == tab.address
        else { return nil }
        return page.navigation.pictureIdentity
    }

    /// Serializes small, on-demand pictures for this window without waking background tabs.
    ///
    /// - Parameters:
    ///   - tab: A visible card.
    ///   - token: The document identity when its presentation began.
    ///   - sidebar: Require a matching background hover when the request comes from the sidebar.
    /// - Returns: A temporary picture, or nil if cancelled, ineligible or replaced during capture.
    func picture(_ tab: Tab, token: UUID, sidebar: Bool = false) async -> PlatformImage? {
        guard !Task.isCancelled, token == pictureToken(tab), waitingForPicture.count < 9 else { return nil }
        if capturing {
            await withCheckedContinuation { waitingForPicture.append($0) }
        } else {
            capturing = true
        }
        defer {
            if waitingForPicture.isEmpty { capturing = false } else { waitingForPicture.removeFirst().resume() }
        }
        guard !Task.isCancelled, token == pictureToken(tab), let page = pages[tab.id],
            !sidebar || hoverTab(tab.id) == tab,
            let capture = page.navigation.tabPicture, let image = await capture(true), !Task.isCancelled,
            !sidebar || hoverTab(tab.id) == tab,
            token == pictureToken(tab), pages[tab.id] === page
        else { return nil }
        return image
    }

    /// Reads a saved picture without waking its page.
    ///
    /// - Parameter tab: A card from the current session.
    /// - Returns: A thumbnail only for a matching ordinary sleeping document.
    func sleepingPicture(_ tab: Tab) -> PlatformImage? {
        guard allowsPictures, tab.state == .asleep, let saved = sleeping[tab.id],
            saved.address == tab.address
        else { return nil }
        return saved.picture
    }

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

    /// Where each tab stood the last time one was looked up.
    @ObservationIgnored private var places: [UUID: Int] = [:]

    /// Finds a tab without going through the whole list each time.
    ///
    /// - Parameter id: A window-local tab identifier.
    /// - Returns: The tab, or nil once it closed.
    func tab(_ id: UUID) -> Tab? {
        let tabs = session.tabs
        if let place = places[id], tabs.indices.contains(place), tabs[place].id == id { return tabs[place] }
        places = Dictionary(tabs.enumerated().map { ($1.id, $0) }) { first, _ in first }
        return places[id].map { tabs[$0] }
    }

    /// Ephemeral grouping for an ordinary window's extension events.
    let extensionWindow = UUID()

    /// Whether this window has no ordinary tab storage or export destinations.
    var isPrivate: Bool { store == nil }

    /// Whether this ordinary window can hold a temporary picture of a page.
    var allowsPictures: Bool { store != nil }

    /// Whether a recently closed destination can be recovered here.
    private(set) var canReopen = false
    /// Whether the last reopened destination can be closed again.
    private(set) var canReclose = false
    private let closures: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.levelsOfUndo = 10
        return manager
    }()

    private let makePage: (PageRestoration) -> any TabContent
    private let store: (any TabStore)?
    /// Whether a blank tab presents native content instead of a supplied test document.
    let usesStartPage: Bool
    private let delay: Duration
    private var pendingVisits = Set<UUID>()
    private var window: UUID?
    /// Whether the saved tabs of this window couldn’t be read, so nothing may replace or delete them.
    private(set) var unreadable = false
    @ObservationIgnored private var pages: [UUID: any TabContent] = [:]
    @ObservationIgnored private var labels: [UUID: PageDecoration] = [:]
    @ObservationIgnored private var pictures: [UUID] = []
    @ObservationIgnored private var sleeping: [UUID: PageRestoration] = [:]
    @ObservationIgnored private var timers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var write: (task: Task<Void, Never>, isRetry: Bool, window: UUID)?

    /// Creates an unloaded tab list with a page factory supplied by the app.
    ///
    /// - Parameters:
    ///   - store: Storage for ordinary tabs. Pass nil for private browsing.
    ///   - delay: How long an inactive page remains live before a sleep check.
    ///   - usesStartPage: Leave an empty tab free of a page engine.
    ///   - makePage: Creates a page for a selected destination.
    init(
        store: (any TabStore)?, delay: Duration = .seconds(300), usesStartPage: Bool = false,
        makePage: @escaping (PageRestoration) -> any TabContent
    ) {
        self.store = store
        self.delay = delay
        self.usesStartPage = usesStartPage
        self.makePage = makePage
    }

    /// Restores a session or starts with its closed pins before creating any website.
    ///
    /// - Parameters:
    ///   - id: The window whose tabs should be loaded.
    ///   - fresh: Keep only closed pins when opening an ordinary browser window.
    ///   - resting: Load nothing, not even the tab that was on screen. Every tab stays in the list.
    ///   - share: Receives the saved session and returns the closed pins of the space, or `nil` to keep this window’s own.
    func restore(
        _ id: UUID, fresh: Bool = false, resting: Bool = false, share: ((TabSession?) async -> [Tab]?)? = nil
    ) async {
        guard !ready, window == nil else { return }
        window = id
        #if !PLUME_STORE
            if !isPrivate { ChromeTabs.shared.register(self, id: extensionWindow) }
        #endif
        var saved: TabSession?
        do {
            saved = try await store?.load(id)
        } catch {
            guard !Task.isCancelled, window == id else { return }
            storageFailed = true
            unreadable = true
        }
        guard !Task.isCancelled, window == id else { return }
        let pins = await share?(saved)
        guard !Task.isCancelled, window == id else { return }
        if saved != nil || pins?.isEmpty == false {
            var next = saved ?? (fresh ? TabSession(tabs: [], selection: nil) : .initial)
            next.tabs = next.tabs.filter(\.pinned) + next.tabs.filter { !$0.pinned }
            let ordered = next
            if fresh { next = TabSession(tabs: next.closedPins, selection: nil) }
            if let pins { (next, unshownPins) = next.mirroring(pins) }
            session = next.tabs.isEmpty ? .initial : next
            if saved == nil || session != ordered { save() }
            for tab in session.tabs where tab.pinned {
                if let data = tab.pinIcon { decoration(for: tab.id).display(data.base64EncodedString()) }
            }
        }
        // An empty start tab loads nothing, so it can take the place of the page that waits.
        if resting { session.selection = session.tabs.first(where: isEmptyStart)?.id }
        #if DEBUG
            // Only the first window makes the sample pins. The next ones receive them like any other pin.
            let samples = ["-uitest-start", "-uitest-sidebar"].first(where: CommandLine.arguments.contains)
            let isFirst = pins?.isEmpty != false
            if isFirst, samples == "-uitest-start" {
                populateShelf()
            } else if isFirst, samples != nil {
                populateSidebar(many: CommandLine.arguments.contains("-uitest-many-tabs"))
            }
        #endif
        ready = true
        #if DEBUG
            if isFirst, samples != nil { pinsChanged?() }
        #endif
        if let selected { activate(selected) }
        loadPictures()
    }

    // Show thumbnails immediately. Never let a late reply replace a subsequent edit or wake a page.
    private func loadPictures() {
        loadingPictures?.cancel()
        guard let id = window else { return }
        let pins = session.tabs.filter {
            $0.pinned && $0.artwork?.packed != nil && $0.artwork?.image.width != IsolatedImage.pinSide
        }
        guard !pins.isEmpty else { return }
        loadingPictures = Task { [weak self] in
            for pin in pins {
                guard !Task.isCancelled else { return }
                guard let image = pin.artwork, let expanded = await image.expanded() else { continue }
                guard !Task.isCancelled, let self, window == id else { return }
                guard let index = session.tabs.firstIndex(where: { $0.id == pin.id }),
                    session.tabs[index].pinned, session.tabs[index].savedAddress == pin.savedAddress,
                    session.tabs[index].artwork == image
                else { continue }
                session.tabs[index].artwork = expanded
            }
        }
    }

    /// Adds an article tab and makes it current.
    ///
    /// - Returns: The new tab, or nil when the window can’t add one.
    @discardableResult func add() -> UUID? {
        guard ready, session.tabs.count < 1000 else { return nil }
        let tab = Tab()
        session.tabs.append(tab)
        select(tab.id)
        return tab.id
    }

    /// Opens a confirmed link beside the original tab and its children.
    ///
    /// - Parameters:
    ///   - address: The destination confirmed in browser controls.
    ///   - source: The selected page offering the link.
    func openChild(_ address: WebAddress, from source: PageNavigation) {
        guard let id = insertChild(address, from: source) else { return }
        select(id)
    }

    private func insertChild(_ address: WebAddress, from source: PageNavigation) -> UUID? {
        guard ready, session.tabs.count < 1000, address.url.scheme?.lowercased() == "https",
            current?.navigation === source, let tab = selected
        else { return nil }
        let root = tab.parent ?? tab.id
        guard let last = session.tabs.lastIndex(where: { $0.id == root || $0.parent == root }) else { return nil }
        let child = Tab(address: address, parent: root, state: .asleep)
        session.tabs.insert(child, at: max(last + 1, pinCount))
        pendingVisits.insert(child.id)
        return child.id
    }

    private func append(_ address: WebAddress, selecting: Bool) -> UUID? {
        guard address.url.scheme?.lowercased() == "https" else { return nil }
        let tab = Tab(address: address, state: .asleep)
        session.tabs.append(tab)
        pendingVisits.insert(tab.id)
        if selecting { select(tab.id) } else { save() }
        return tab.id
    }

    private func tab(showing page: PageNavigation) -> UUID? { pages.first { $0.value.navigation === page }?.key }

    #if !PLUME_STORE
        private func add(_ panel: ChromePanel) -> UUID? {
            let tab = Tab(extensionPage: true)
            panels[tab.id] = panel
            panel.onClose = { [weak self] in self?.close(tab.id) }
            panel.openWebsite = { [weak self] address in _ = self?.openTab(address, selecting: true) }
            decoration(for: tab.id).rename(panel.details.name)
            session.tabs.append(tab)
            select(tab.id)
            guard session.selection == tab.id else {
                panels[tab.id] = nil
                remove([tab.id])
                return nil
            }
            return tab.id
        }
    #endif

    /// Selects the next row in the requested direction, stopping at the ends.
    ///
    /// - Parameter offset: A single step forward or backward.
    func advance(by offset: Int) {
        guard offset == 1 || offset == -1 else { return }
        if groups.isEmpty {
            let index = session.tabs.firstIndex { $0.id == session.selection } ?? (offset > 0 ? -1 : session.tabs.count)
            let next = index + offset
            if session.tabs.indices.contains(next) { select(session.tabs[next].id) }
            return
        }
        let visible = sidebarOrder(includingClosed: true)
        let index = visible.firstIndex { $0 == session.selection } ?? (offset > 0 ? -1 : visible.count)
        let next = index + offset
        if visible.indices.contains(next) { select(visible[next]) }
    }

    /// Open and sleeping tabs in sidebar order, including the left-to-right order of split pages.
    var openTabs: [Tab] {
        let tabs = session.tabs
        if groups.isEmpty { return tabs.filter { $0.state != .closed } }
        let byID = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        return sidebarOrder(includingClosed: false).compactMap { byID[$0] }.filter { $0.state != .closed }
    }

    /// All Tabs keeps regular sleeping pages but hides pins until their pages are running.
    var overviewTabs: [Tab] {
        openTabs.filter { !$0.pinned || $0.state == .open }
    }

    /// The display caption used by tab commands, matching the corresponding sidebar row.
    /// - Parameter tab: A tab belonging to this window.
    /// - Returns: Its current display name or the native start page name.
    func caption(for tab: Tab) -> String {
        let badge = decoration(for: tab.id)
        return tab.pinCaption ?? tab.address.map { PageDecoration.caption(title: badge.title, site: $0.authority) }
            ?? badge.title ?? (usesStartPage ? String(localized: "Start page") : String(localized: "Offline article"))
    }

    /// Keyboard shortcut for an index in the current open-tab order.
    /// - Parameters:
    ///   - index: A zero-based position in the supplied open list.
    ///   - count: The number of open tabs.
    /// - Returns: One through eight, nine for the final entry, or nil in the middle of a longer list.
    static func openTabShortcut(at index: Int, count: Int) -> Int? {
        guard index >= 0, index < count else { return nil }
        if index < 8 { return index + 1 }
        return index == count - 1 ? 9 : nil
    }

    /// Selects an open tab in sidebar order without reopening a closed pin.
    ///
    /// - Parameter number: A one-based position from one to eight, or nine for the final open tab.
    func selectOpenTab(_ number: Int) {
        guard ready, (1...9).contains(number) else { return }
        let order = openTabs
        if number == 9 {
            if let tab = order.last { select(tab.id) }
        } else if number <= order.count {
            select(order[number - 1].id)
        }
    }

    private func sidebarOrder(includingClosed: Bool) -> [UUID] {
        var visible: [UUID] = []
        visible.reserveCapacity(session.tabs.count)
        for block in blocks where includingClosed || session.tabs[block.index].state != .closed {
            if let pair = block.group?.pair {
                visible.append(pair.first)
                visible.append(pair.second)
            } else {
                visible.append(block.id)
            }
        }
        return visible
    }

    /// Brings an existing tab forward, waking it if needed.
    ///
    /// - Parameter id: The identity to display.
    func select(_ id: UUID) {
        guard ready, session.selection != id, let index = session.tabs.firstIndex(where: { $0.id == id }) else {
            return
        }
        let previousPeer = session.selection.flatMap { pair?.other($0) }
        if grouped || groups[id] != nil {
            guard current?.relinquishInput() != false else { return }
            current?.navigation.passive = true
            if let outgoing = current?.navigation { outgoing.devices?.cancel(outgoing) }
            if current?.navigation.hasCall != true { current?.navigation.revoke() }
            current?.navigation.revokeLocation()
            current?.navigation.extensionFocus?(false)
            current?.navigation.paired = false
        }
        current?.navigation.dismissPanels()
        let previous = session.selection
        session.selection = id
        if let previousPeer, previousPeer != id, pair?.other(id) != previousPeer {
            pages[previousPeer]?.navigation.paired = false
            schedule(previousPeer)
        }
        if let previous {
            if let old = session.tabs.firstIndex(where: { $0.id == previous }) {
                session.tabs[old].inactiveSince = .now
            }
            schedule(previous)
        }
        session.tabs[index].inactiveSince = nil
        timers.removeValue(forKey: id)?.cancel()
        session.tabs[index].state = .open
        activate(session.tabs[index])
        save()
    }

    private func isEmptyStart(_ tab: Tab) -> Bool {
        !tab.transient && !tab.pinned && tab.address == nil && tab.state == .open
            && pages[tab.id] == nil && sleeping[tab.id] == nil && groups[tab.id] == nil
    }

    /// Whether this window can show a native start page without replacing a document.
    var canShowStartPage: Bool {
        ready && usesStartPage
            && (session.selection == nil || session.tabs.count < 1000 || session.tabs.contains(where: isEmptyStart))
    }

    /// Selects an empty start tab, creating one only if needed.
    /// - Returns: Whether the shelf is visible and ready to accept a search.
    @discardableResult
    func showStartPage() -> Bool {
        guard canShowStartPage else { return false }
        if session.selection == nil || selected.map(isEmptyStart) == true { return true }
        if let empty = session.tabs.first(where: isEmptyStart) {
            select(empty.id)
        } else {
            add()
        }
        return selected.map(isEmptyStart) == true
    }

    /// Checks whether a pin can return without replacing a page.
    ///
    /// - Parameter home: The original start tab, or nil for a fresh window.
    /// - Returns: Whether the shelf still exists or a fresh one fits.
    func canReturnToShelf(_ home: UUID?) -> Bool {
        guard ready, usesStartPage, selected?.pinned == true else { return false }
        guard let home else { return session.tabs.count < 1000 }
        return session.tabs.contains { $0.id == home && isEmptyStart($0) }
    }

    /// Restores the shelf, creating a start tab only on the first return from a fresh window.
    ///
    /// - Parameter home: The previous start tab if one existed.
    /// - Returns: The selected shelf identity for further reversals, or nil if unavailable.
    func returnToShelf(_ home: UUID?) -> UUID? {
        guard canReturnToShelf(home) else { return nil }
        if let home { select(home) } else { add() }
        guard current == nil, selected?.transient == false else { return nil }
        return session.selection
    }

    /// Starts an explicit visit without saving the address until it commits.
    ///
    /// - Parameters:
    ///   - address: The destination checked by the app for this submission.
    ///   - authorization: An incoming app request. Only a matching transaction needs the WebKit callback handler.
    ///   - loopback: A sign-in that an app on this Mac waits for on a local port. Either engine can finish it.
    /// - Returns: Whether there was room to start the visit.
    func visitFromStart(
        _ address: WebAddress, authorization: ExternalAppCallback? = nil, loopback: LoopbackReturn? = nil
    ) -> Bool {
        guard ready, usesStartPage, current == nil else { return false }
        if selected == nil { add() }
        guard var tab = selected, tab.address == nil, !tab.transient else { return false }
        tab.address = address
        #if os(macOS)
            let callback = authorization.flatMap { $0.authorizes(address) ? $0 : nil }
            if callback != nil {
                sleeping[tab.id] = PageRestoration(address: address, engine: .webKit)
            }
        #endif
        activate(tab)
        #if os(macOS)
            current?.navigation.externalCallback = callback
            current?.navigation.loopback = loopback
        #endif
        current?.navigation.recordInitialVisit = true
        return current != nil
    }

    private func activate(_ tab: Tab) {
        recent.visit(tab.id)
        current = pageForDisplay(tab)
        current?.navigation.passive = false
        current?.navigation.paired = grouped
        showCompanion(for: tab.id)
    }

    private func showCompanion(for id: UUID) {
        guard let other = pair?.other(id), let index = session.tabs.firstIndex(where: { $0.id == other }) else {
            return
        }
        timers.removeValue(forKey: other)?.cancel()
        session.tabs[index].state = .open
        session.tabs[index].inactiveSince = nil
        let peer = pageForDisplay(session.tabs[index])
        peer?.navigation.passive = true
        peer?.navigation.paired = true
    }

    private func pageForDisplay(_ tab: Tab) -> (any TabContent)? {
        if tab.transient { return nil }
        if let page = pages[tab.id] { return page }
        if usesStartPage && tab.address == nil && sleeping[tab.id] == nil { return nil }
        let id = tab.id
        pictures.removeAll { $0 == id }
        let restoration = sleeping.removeValue(forKey: id) ?? PageRestoration(address: tab.address)
        let page = makePage(restoration)
        pages[id] = page
        page.navigation.reserveCall = { [weak self, weak source = page.navigation] in
            guard let self, let source, current?.navigation === source, pages[id]?.navigation === source,
                !isPrivate
            else { return false }
            callers = callers.filter { $0.value.page?.hasCall == true }
            callers[id] = Caller(page: source)
            return true
        }
        if pendingVisits.remove(id) != nil { page.navigation.recordInitialVisit = true }
        page.navigation.isReopened = restoration.isReopened
        page.navigation.allowsTabPicture = allowsPictures
        if !isPrivate, restoration.httpVisit == nil { page.navigation.extensionWindow = extensionWindow }
        if !isPrivate, let page = page as? BrowserModel {
            page.navigation.onPrintRequest = { [weak self, weak page] in
                guard let self, let page, current?.navigation === page.navigation else { return }
                page.requestPrint()
            }
        }
        page.navigation.routeSubmission = { [weak self, weak page, weak source = page.navigation] address in
            guard let self, let source, session.selection == id, let tab = selected,
                current?.navigation === source, pages[id]?.navigation === source, !source.passive,
                !source.previewOnly, source.finishAuthentication == nil, source.failure == nil,
                address.url.scheme == "https"
            else { return false }
            // A page nobody has seen yet has nothing to lose. A visible one stays unless its engine changes.
            if (page as? BrowserModel)?.phase == .loading {
                guard source.externalCallback == nil else { return false }
            } else {
                #if PLUME_STORE
                    return false
                #else
                    guard let engines = source.engines, case .web(let currentAddress, true) = source.location,
                        DeviceRequest.authority(address) != DeviceRequest.authority(currentAddress),
                        engines.engine(for: address) != source.engine
                    else { return false }
                #endif
            }
            source.onLocation = nil
            pages.removeValue(forKey: id)?.close()
            sleeping[id] = PageRestoration(address: address)
            activate(tab)
            current?.navigation.recordInitialVisit = true
            return true
        }
        page.navigation.replacePage = {
            [weak self, weak source = page.navigation, isolated = restoration.httpVisit != nil] next in
            guard let self, let source, session.selection == id, let tab = selected,
                current?.navigation === source, pages[id]?.navigation === source,
                !source.passive, !source.isLoading, !source.previewOnly, source.finishAuthentication == nil
            else { return }
            guard next.localSession == nil else { return }
            var next = next
            if let visit = next.httpVisit {
                guard source.currentHTTPVisit == visit, source.externalCallback == nil,
                    next.address?.url == visit.plain, next.engine == .webKit
                else { return }
                if isolated, source.sharesLocalSession(with: visit) {
                    next.localSession = source.localSession
                }
            } else if next.engine != nil {
                // An engine swap reopens exactly the committed secure page.
                guard case .web(let committed, _) = source.location, next.address == committed,
                    committed.url.scheme == "https", !isolated
                else { return }
            } else {
                guard isolated, next.address?.url.scheme == "https" else { return }
            }
            source.onLocation = nil
            pages.removeValue(forKey: id)?.close()
            sleeping[id] = next
            activate(tab)
            #if !PLUME_STORE
                if next.engine == .webKit { ChromiumEngine.shared.releaseIfUnused() }
            #endif
            current?.navigation.recordInitialVisit = next.httpVisit == nil
        }
        page.navigation.reopen = { [weak self, weak source = page.navigation] next in
            guard let self, let source, pages[id]?.navigation === source, !source.previewOnly,
                source.finishAuthentication == nil, source.externalCallback == nil
            else { return false }
            return reopen(id, with: next)
        }
        page.navigation.openBackgroundTab = { [weak self, weak source = page.navigation] address in
            guard let self, let source, session.selection == id, pages[id]?.navigation === source,
                source.canAnswerDevice, insertChild(address, from: source) != nil
            else { return false }
            save()
            return true
        }
        page.navigation.openClickedTab = { [weak self] address in
            guard let self, session.selection == id, let source = current?.navigation,
                pages[id]?.navigation === source, source.canAnswerDevice
            else { return false }
            #if os(iOS)
                if let transition {
                    transition { openChild(address, from: source) }
                    return session.selection != id
                }
            #endif
            openChild(address, from: source)
            return session.selection != id
        }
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
            let prior = self.session.tabs[index].address
            let home = self.session.tabs[index].savedAddress
            if self.session.tabs[index].pinned {
                self.session.tabs[index].pinHome = home == address ? nil : home
            }
            if prior?.authority != address?.authority || prior?.url.scheme != address?.url.scheme {
                self.iconWrites.removeValue(forKey: id)?.cancel()
                if !self.session.tabs[index].pinned { self.session.tabs[index].pinIcon = nil }
            }
            self.session.tabs[index].address = address
            self.followHome(of: self.session.tabs[index])
            if id != self.session.selection { self.schedule(id) }
            self.save()
            // An empty tab that was pinned first learns its address here.
            if self.session.tabs[index].pinned, self.session.tabs[index].savedAddress != home { self.pinsChanged?() }
        }
        return page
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
        if store != nil {
            label.onReusableIcon = { [weak self] image in self?.rememberIcon(image, for: id) }
        }
        labels[id] = label
        return label
    }

    private func rememberIcon(_ image: CGImage, for id: UUID) {
        guard store != nil, let tab = session.tabs.first(where: { $0.id == id }), tab.pinned,
            let address = tab.address, address.url.scheme == "https", address == tab.savedAddress
        else { return }
        iconWrites[id]?.cancel()
        iconWrites[id] = Task { [weak self] in
            let bytes = await PageDecoration.savedIcon(image)
            guard let self, !Task.isCancelled else { return }
            iconWrites[id] = nil
            guard let bytes, labels[id]?.reusableIcon === image,
                let index = session.tabs.firstIndex(where: { $0.id == id && $0.pinned }),
                session.tabs[index].savedAddress == address, session.tabs[index].address == address,
                session.tabs[index].address?.url.scheme == "https", session.tabs[index].pinIcon != bytes
            else { return }
            session.tabs[index].pinIcon = bytes
            save()
            pinIconChanged?()
        }
    }

    /// The icons of pins whose open page moved on to another site.
    private var homeIcons: [UUID: PageDecoration] = [:]

    /// Whether a pinned tab shows another site than the one it is pinned for.
    ///
    /// - Parameter tab: A tab from this window.
    /// - Returns: False for an ordinary tab and for another page of the same site.
    func isAway(_ tab: Tab) -> Bool {
        guard tab.pinned, let home = tab.pinHome, let address = tab.address else { return false }
        return home.authority != address.authority
    }

    /// The picture of a pin, which stays that of its own site while its page is somewhere else.
    ///
    /// - Parameter tab: A pinned tab from this window.
    /// - Returns: Nil until a picture is known.
    func pinImage(for tab: Tab) -> CGImage? {
        tab.artwork?.image ?? (isAway(tab) ? homeIcons[tab.id]?.icon : decoration(for: tab.id).icon)
    }

    private func followHome(of tab: Tab) {
        guard isAway(tab), let data = tab.pinIcon else {
            if homeIcons[tab.id] != nil { homeIcons[tab.id] = nil }
            return
        }
        guard homeIcons[tab.id] == nil else { return }
        let icon = PageDecoration()
        homeIcons[tab.id] = icon
        icon.display(data.base64EncodedString())
    }

    /// Whether this window can hold one more tab.
    ///
    /// Closed pins count too.
    var hasRoom: Bool { session.tabs.count < 1000 }

    /// Pins the site that a pinned tab moved on to.
    ///
    /// The open page becomes the new pin, last in the group. The first site keeps its place, name and picture as a
    /// closed pin.
    ///
    /// - Parameter id: A pinned tab that shows another site.
    /// - Returns: False when the tab is still at home or the window is full.
    @discardableResult func pinAnotherSite(_ id: UUID) -> Bool {
        guard ready, hasRoom, let index = session.tabs.firstIndex(where: { $0.id == id }),
            isAway(session.tabs[index]), let site = session.tabs[index].address?.authority
        else { return false }
        var home = session.tabs[index], tab = home
        home.id = UUID()
        home.address = home.pinHome
        home.pinHome = nil
        home.parent = nil
        home.state = .closed
        tab.pinHome = nil
        tab.customName = nil
        tab.artwork = nil
        tab.pinIcon = nil
        tab.pinTitle = ShortName.clean(PageDecoration.caption(title: labels[id]?.title, site: site))
        if let data = home.pinIcon { decoration(for: home.id).display(data.base64EncodedString()) }
        var rows = session.tabs
        rows[index] = home
        rows.insert(tab, at: rows.prefix(while: \.pinned).count)
        session.tabs = rows
        homeIcons[id] = nil
        if let image = labels[id]?.reusableIcon { rememberIcon(image, for: id) }
        save()
        pinsChanged?()
        return true
    }

    /// Pin presented in this window's editor, independent of sidebar visibility.
    var editingPin: Tab?

    /// Tells whether a pin can have its own name, icon and address in this window.
    ///
    /// - Parameter tab: A tab from this window.
    /// - Returns: True for a saved HTTPS pin, which private windows never have.
    func canEdit(_ tab: Tab) -> Bool {
        !isPrivate && tab.pinned && !tab.transient && tab.savedAddress?.url.scheme == "https"
    }

    /// Saves a change only if the original pin is still in this ordinary window.
    ///
    /// A new address never moves an open page. The pin goes there the next time it opens.
    ///
    /// - Parameters:
    ///   - original: The pin at the time the editor opened.
    ///   - name: A user label or an empty string to restore the default.
    ///   - artwork: A selected thumbnail or nil for the website icon.
    ///   - address: The HTTPS destination from now on, or nil to keep the saved one.
    /// - Returns: False when the destination or customization changed while editing.
    func customize(_ original: Tab, name: String, artwork: PinArtwork?, address: WebAddress? = nil) -> Bool {
        guard ready, !unreadable, canEdit(original), address == nil || address?.url.scheme == "https",
            let index = session.tabs.firstIndex(where: { $0.id == original.id })
        else { return false }
        var tab = session.tabs[index]
        guard tab.pinned, !tab.transient, tab.hasSamePin(as: original) else { return false }
        tab.customName = ShortName.clean(name)
        tab.artwork = artwork
        if let address, address != tab.savedAddress {
            // The old site's name and icon say nothing about the new one.
            if address.authority != tab.savedAddress?.authority { tab.pinTitle = nil }
            tab.pinIcon = nil
            homeIcons[tab.id] = nil
            iconWrites.removeValue(forKey: tab.id)?.cancel()
            if tab.state == .closed {
                tab.address = address
                tab.pinHome = nil
                labels[tab.id]?.clear()
            } else {
                tab.pinHome = tab.address == address ? nil : address
            }
        }
        guard tab != session.tabs[index] else { return true }
        session.tabs[index] = tab
        save()
        pinsChanged?()
        return true
    }

    /// Pins a destination at the end of the pinned group or returns it to the ordinary list.
    ///
    /// - Parameter id: The tab to move. Unpinning a closed destination removes it.
    func togglePin(_ id: UUID) {
        guard let tab = session.tabs.first(where: { $0.id == id }), !tab.transient else { return }
        if tab.state == .closed {
            remove([id])
            if session.tabs.isEmpty { add() } else { save() }
            pinsChanged?()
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
    /// - Returns: Whether the tab actually moved.
    @discardableResult
    func move(_ id: UUID, before target: UUID?, pinned: Bool) -> Bool {
        guard ready, id != target, let source = session.tabs.firstIndex(where: { $0.id == id }),
            !pinned || !session.tabs[source].transient,
            pinned || session.tabs[source].state != .closed
        else { return false }
        var rows = session.tabs
        var tab = rows.remove(at: source)
        let affectsPins = pinned || tab.pinned
        let newlyPinned = pinned && !tab.pinned
        tab.pinned = pinned
        if newlyPinned, let site = tab.address?.authority {
            tab.pinTitle = ShortName.clean(PageDecoration.caption(title: labels[id]?.title, site: site))
        }
        if !pinned { tab.unpin() }
        tab.parent = nil
        let offset: Int
        if let target {
            guard let index = rows.firstIndex(where: { $0.id == target && $0.pinned == pinned }) else { return false }
            offset = index
        } else {
            offset = pinned ? rows.prefix(while: \.pinned).count : rows.count
        }
        rows.insert(tab, at: offset)
        guard session.tabs != rows else { return false }
        session.tabs = rows
        if !pinned {
            iconWrites.removeValue(forKey: id)?.cancel()
            homeIcons[id] = nil
        }
        if newlyPinned, let image = labels[id]?.reusableIcon { rememberIcon(image, for: id) }
        save()
        if affectsPins { pinsChanged?() }
        return true
    }

    private func remove(_ ids: Set<UUID>) {
        for id in ids {
            files.removeValue(forKey: id)?.close()
            iconWrites.removeValue(forKey: id)?.cancel()
        }
        // One change to a local copy. Looking at each tab through the observed list made this slow with many tabs.
        var rows = session.tabs
        rows.removeAll { ids.contains($0.id) }
        for child in rows.indices where rows[child].parent.map(ids.contains) == true { rows[child].parent = nil }
        session.tabs = rows
        for id in ids { labels.removeValue(forKey: id)?.clear() }
    }

    /// Toggles the selected page's exemption from automatic sleep.
    func toggleAwake() {
        guard let index = session.tabs.firstIndex(where: { $0.id == session.selection }) else { return }
        guard !session.tabs[index].transient else { return }
        session.tabs[index].keepAwake.toggle()
        save()
    }

    /// Retries an eligible initial HTTPS GET in its original engine, otherwise restores the committed tab.
    func retrySelected() {
        guard let tab = selected, let page = pages.removeValue(forKey: tab.id) else { return }
        let draft = page.draft
        let navigation = page.navigation
        #if PLUME_STORE
            let initialChromium = false
        #else
            let initialChromium = navigation.engine == .chromium && tab.address == nil
        #endif
        if let failure = navigation.failure, failure != .certificate,
            failure == .proxyBlocked || initialChromium, let target = navigation.retryAddress,
            target.url.scheme?.lowercased() == "https"
        {
            // A shelf submission has no tab address until commit. Never persist the failed request.
            sleeping[tab.id] = PageRestoration(address: target, engine: navigation.engine)
            if tab.address == nil || navigation.recordInitialVisit { pendingVisits.insert(tab.id) }
        }
        page.navigation.onLocation = nil
        page.close()
        activate(tab)
        current?.draft = draft
    }

    #if os(iOS)
        /// Starts the selected tab over with another address after its first page never opened.
        ///
        /// Touch keeps one tab for a typed address, where the Mac's command bar opens a new one.
        ///
        /// - Parameter address: The checked destination.
        /// - Returns: False if the selected page did open or the address can't become a secure request.
        func startOver(with address: WebAddress) -> Bool {
            guard ready, let id = session.selection, (current as? BrowserModel)?.phase == .failed else { return false }
            return reopen(id, with: PageRestoration(address: address))
        }

    #endif

    /// Replaces a page whose connections must end.
    ///
    /// Only a visible tab loads again right away.
    private func reopen(_ id: UUID, with next: PageRestoration) -> Bool {
        guard next.address?.url.scheme == "https", let page = pages[id],
            let index = session.tabs.firstIndex(where: { $0.id == id && !$0.transient })
        else { return false }
        let draft = page.draft
        pages[id] = nil
        timers.removeValue(forKey: id)?.cancel()
        page.navigation.onLocation = nil
        page.close()
        sleeping[id] = next
        if session.tabs[index].address == nil { pendingVisits.insert(id) }
        if let selection = session.selection, id == selection {
            activate(session.tabs[index])
        } else if let selection = session.selection, pair?.other(id) == selection {
            showCompanion(for: selection)
        } else {
            session.tabs[index].state = .asleep
        }
        if !draft.isEmpty { pageForDisplay(session.tabs[index])?.draft = draft }
        return true
    }

    /// Command-W reaches the window only on the last empty start page, ignoring closed pins.
    var closeShortcutTargetsWindow: Bool {
        guard ready else { return false }
        guard let tab = selected else { return true }
        return tab.address == nil && !tab.transient && !tab.localFile && (!usesStartPage || current == nil)
            && !session.tabs.contains { $0.id != tab.id && $0.state != .closed }
    }

    /// Closes one open tab, leaving the last empty start page for the window to handle.
    ///
    /// - Returns: True if the command was handled here. Otherwise the window can close normally.
    func closeForShortcut() -> Bool {
        guard !closeShortcutTargetsWindow else { return false }
        if ready { closeSelected() }
        return true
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
        let sibling = groups[id]?.pair?.other(id)
        retire(id)
        if store != nil, !tab.transient {
            let group = !closures.isRedoing
            if group { closures.beginUndoGrouping() }
            closures.registerUndo(withTarget: self) { model in model.reopen(tab, at: index) }
            if group {
                closures.endUndoGrouping()
                refreshHistory()
            }
        }
        if tab.pinned {
            session.tabs[index] = home(tab)
        } else {
            remove([id])
        }
        guard session.selection == id else { save(); return }
        current = nil
        session.selection = nil
        if let sibling, session.tabs.contains(where: { $0.id == sibling }) {
            select(sibling)
        } else if let next = session.tabs.first(where: { $0.state != .closed }) {
            select(next.id)
        } else if session.tabs.isEmpty {
            add()
        } else {
            save()
        }
    }

    /// Ends the page of a tab that is about to close, with everything that belongs to it.
    private func retire(_ id: UUID) {
        pendingVisits.remove(id)
        recent.remove(id)
        ungroup(id)
        #if os(macOS)
            if let page = settingsPages.removeValue(forKey: id) {
                page.onRetire = nil
                page.close()
            }
        #endif
        #if !PLUME_STORE
            if let panel = panels.removeValue(forKey: id) {
                panel.onClose = nil
                panel.close()
            }
        #endif
        timers.removeValue(forKey: id)?.cancel()
        pictures.removeAll { $0 == id }
        sleeping[id] = nil
        pages[id]?.navigation.onLocation = nil
        pages.removeValue(forKey: id)?.close()
        homeIcons[id] = nil
    }

    /// The closed form of a pin, back on its own site and with its own icon.
    private func home(_ pin: Tab) -> Tab {
        var closed = pin
        if let home = pin.pinHome {
            closed.address = home
            closed.pinHome = nil
            labels[pin.id]?.clear()
            if let data = pin.pinIcon { decoration(for: pin.id).display(data.base64EncodedString()) }
        }
        closed.state = .closed
        return closed
    }

    /// Closes many tabs in one step and writes the list once, so a full window closes without a pause.
    ///
    /// Only the last ones close one by one, because Undo Close Tab remembers no more than those.
    ///
    /// - Parameter ids: The tabs to close. The selected one stays, because closing it would wake another.
    func closeAll(_ ids: [UUID]) {
        guard ready else { return }
        let leaving = ids.compactMap(tab).filter { $0.id != session.selection && $0.state != .closed }
        let recalled = Set(leaving.filter { !$0.transient }.suffix(closures.levelsOfUndo).map(\.id))
        savesLater = true
        var gone = Set<UUID>()
        var pins: [UUID: Tab] = [:]
        for tab in leaving where !recalled.contains(tab.id) {
            retire(tab.id)
            if tab.pinned { pins[tab.id] = home(tab) } else { gone.insert(tab.id) }
        }
        if !pins.isEmpty { session.tabs = session.tabs.map { pins[$0.id] ?? $0 } }
        if !gone.isEmpty { remove(gone) }
        for id in ids where recalled.contains(id) { close(id) }
        savesLater = false
        save()
    }

    /// Restores one closed destination without recovering a document or an edit.
    func undoClose() {
        guard ready, closures.canUndo, session.tabs.count < 1000 else { return }
        closures.undo()
        refreshHistory()
    }

    /// Closes the same destination again only while it remains selected and unchanged.
    func redoClose() {
        guard ready, closures.canRedo else { return }
        closures.redo()
        refreshHistory()
    }

    /// Forgets the closed tabs that Undo Close Tab could bring back.
    ///
    /// Call it when history is deleted, because a closed tab still knows its address.
    func forgetClosed() {
        closures.removeAllActions()
        refreshHistory()
    }

    private func refreshHistory() {
        canReopen = closures.canUndo
        canReclose = closures.canRedo
    }

    private func reopen(_ tab: Tab, at index: Int) {
        if tab.pinned {
            guard session.tabs.contains(where: { $0.id == tab.id && $0.state == .closed }) else { return }
        } else {
            guard !session.tabs.contains(where: { $0.id == tab.id }) else { return }
            var row = tab
            if !session.tabs.contains(where: { $0.id == row.parent && $0.parent == nil }) { row.parent = nil }
            row.state = .open
            session.tabs.insert(row, at: min(session.tabs.count, max(pinCount, index)))
        }
        select(tab.id)
        guard let restored = selected, restored.id == tab.id else { return }
        closures.registerUndo(withTarget: self) { model in
            guard model.selected == restored, model.current?.draft.isEmpty != false else { return }
            model.close(restored.id)
        }
    }

    /// Reopens the first closed pin when no page remains selected.
    func reopenPin() {
        if let pin = session.tabs.first(where: { $0.state == .closed }) { select(pin.id) }
    }

    #if DEBUG
        private func populateShelf() {
            let blank = Tab()
            let names = ["Mail", "Calendar", "Music", "Maps", "Stays", "Trains", "Films", "Weather"]
            let count = CommandLine.arguments.contains("-uitest-more-pins") ? 17 : names.count
            var rows: [Tab] = []
            for index in 0..<count {
                let name = names.indices.contains(index) ? names[index] : "Pin\(index + 1)"
                let url = URL(string: "https://\(name.lowercased()).example")
                let row = Tab(
                    address: url.flatMap { WebAddress($0) }, pinned: true,
                    state: index == 0 || index == 2 ? .asleep : .closed)
                decoration(for: row.id).rename(name)
                rows.append(row)
            }
            session = TabSession(tabs: rows + [blank], selection: blank.id)
            if CommandLine.arguments.contains("-uitest-closed-pins") {
                session = TabSession(tabs: session.closedPins, selection: nil)
            }
        }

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
            guard FakeSite.active else { return }
            Task { [weak self] in
                for i in rows.indices {
                    let artwork = await FakeSite.artwork(i)
                    guard let self, let index = session.tabs.firstIndex(where: { $0.id == rows[i].id }) else { return }
                    session.tabs[index].artwork = artwork
                }
            }
        }

        /// The number of scheduled sleep checks visible to tests.
        var scheduledChecks: Int { timers.count }

        /// Waits for the current idle check without starting another one.
        ///
        /// - Parameter id: The background tab under test.
        func waitForIdleCheck(_ id: UUID) async {
            await timers[id]?.value
        }

        /// Waits for any pictures already being restored without opening a pin.
        func waitForPictures() async {
            await loadingPictures?.value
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
        guard pair?.other(id) == nil, pages[id] != nil, let tab = session.tabs.first(where: { $0.id == id }),
            !tab.keepAwake
        else { return }
        if #unavailable(macOS 27, iOS 27), tab.address != nil { return }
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
        guard !Task.isCancelled, id != session.selection, pair?.other(id) == nil, let page = pages[id],
            session.tabs.contains(where: { $0.id == id && !$0.keepAwake }),
            page.navigation.alertToken == nil,
            let transfer = await page.prepareForSleep(allowPicture: allowsPictures),
            page.navigation.alertToken == nil,
            !Task.isCancelled, id != session.selection, pair?.other(id) == nil, pages[id] === page,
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

    /// Whether a failed archive write left candidates in the sidebar.
    private(set) var archiveFailed = false
    @ObservationIgnored private var archiving = false

    /// Copies sleeping destinations before dropping any matching rows from the window.
    ///
    /// - Parameters:
    ///   - days: The chosen number of unused days.
    ///   - now: The current activation time.
    ///   - persist: The space's encrypted batch writer.
    func tidy(days: Int, now: Date = .now, persist: ([Tab]) async throws -> Void) async {
        guard ready, !isPrivate, !archiving, !unreadable, days > 0, !Task.isCancelled else { return }
        let batch = session.tabs.filter {
            $0.id != session.selection && groups[$0.id] == nil && pages[$0.id] == nil
                && $0.archivable(days: days, now: now)
        }
        guard !batch.isEmpty else { return }
        archiving = true
        defer { archiving = false }
        do {
            try await persist(batch)
            archiveFailed = false
        } catch {
            if !Task.isCancelled { archiveFailed = true }
            return
        }
        guard !Task.isCancelled, ready else { return }
        let saved = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0) })
        let removed = Set(
            session.tabs.compactMap { tab -> UUID? in
                guard saved[tab.id] == tab, tab.id != session.selection, pages[tab.id] == nil,
                    groups[tab.id] == nil
                else { return nil }
                return tab.id
            })
        guard !removed.isEmpty else { return }
        for id in removed {
            labels.removeValue(forKey: id)?.clear()
            sleeping[id] = nil
            recent.remove(id)
            timers.removeValue(forKey: id)?.cancel()
        }
        pictures.removeAll { removed.contains($0) }
        session.tabs.removeAll { removed.contains($0.id) }
        for i in session.tabs.indices where session.tabs[i].parent.map(removed.contains) == true {
            session.tabs[i].parent = nil
        }
        save()
    }

    /// Restores a saved address into a fresh tab before consuming its archive record.
    ///
    /// - Parameter address: The validated address of an archived destination.
    /// - Returns: The new tab identity, or nil when the window cannot accept it.
    func restoreArchived(_ address: WebAddress) -> UUID? {
        guard !isPrivate, ready, !unreadable, address.url.scheme == "https", session.tabs.count < 1000 else {
            return nil
        }
        let tab = Tab(address: address)
        session.tabs.append(tab)
        select(tab.id)
        guard session.selection == tab.id else {
            session.tabs.removeAll { $0.id == tab.id }
            return nil
        }
        return tab.id
    }

    /// Whether one write at the end covers every change of a group.
    @ObservationIgnored private var savesLater = false

    private func save(retrying savedWindow: UUID? = nil) {
        guard !savesLater, let store, let window = savedWindow ?? window, !unreadable else { return }
        hasUnsavedChanges = true
        let previous = write?.task
        previous?.cancel()
        let snapshot = session.tabs.contains(where: \.transient) ? session.restorable : session
        let task = Task { [weak self, snapshot] in
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                try await store.save(snapshot, for: window)
                if !Task.isCancelled { self?.storageFailed = false; self?.hasUnsavedChanges = false }
            } catch {
                if !Task.isCancelled { self?.storageFailed = true }
            }
        }
        write = (task, savedWindow != nil, window)
    }

    /// Waits for the latest write, retrying each failed nonempty snapshot at most once.
    func flush() async {
        for task in iconWrites.values { await task.value }
        while let latest = write {
            await latest.task.value
            guard write?.task == latest.task else { continue }
            write = nil
            if !latest.isRetry, hasUnsavedChanges, !session.tabs.isEmpty {
                save(retrying: latest.window)
            }
        }
    }

    /// Signals a deliberate pin edit to the ordinary window registry.
    @ObservationIgnored var pinsChanged: (() -> Void)?
    /// Signals that a pin learned its site’s icon, which stays on this device.
    @ObservationIgnored var pinIconChanged: (() -> Void)?

    /// Pins of the space that this full window has no room for.
    ///
    /// They still belong to the space, so nothing here may remove them.
    @ObservationIgnored private(set) var unshownPins: [Tab] = []

    /// The closed pins that the other windows of this space should show.
    var sharedPins: [Tab] { session.closedPins + unshownPins }

    /// Shows the pins of the space without replacing, waking or navigating a live page.
    ///
    /// - Parameter pins: Every closed pin of the space in sidebar order.
    /// - Returns: False when the window can’t take them, such as a private one, or a pin isn’t a secure address.
    @discardableResult func showPins(_ pins: [Tab]) -> Bool {
        guard ready, !isPrivate, pins.allSatisfy({ $0.isShared && $0.state == .closed }) else { return false }
        let before = Dictionary(uniqueKeysWithValues: session.tabs.map { ($0.id, $0) })
        let (next, left) = session.mirroring(pins)
        unshownPins = left
        guard next != session else { return true }
        let after = Dictionary(uniqueKeysWithValues: next.tabs.map { ($0.id, $0) })
        for tab in session.tabs where tab.pinned {
            let now = after[tab.id]
            guard now?.pinned != true || now?.savedAddress != tab.savedAddress else { continue }
            iconWrites.removeValue(forKey: tab.id)?.cancel()
            homeIcons[tab.id] = nil
            if tab.state == .closed { labels[tab.id]?.clear() }
            if now == nil { labels[tab.id] = nil }
        }
        session = next
        loadPictures()
        for tab in next.tabs where tab.pinned && tab.pinIcon != before[tab.id]?.pinIcon {
            homeIcons[tab.id] = nil
            followHome(of: tab)
            guard pages[tab.id] == nil, let data = tab.pinIcon else { continue }
            decoration(for: tab.id).display(data.base64EncodedString())
        }
        if session.tabs.isEmpty { add() } else { save() }
        return true
    }

    /// Saves only the closed HTTPS pins from an ordinary window.
    ///
    /// - Returns: Whether the window has a pin snapshot to publish after a successful write.
    func retainPinsOnClose() -> Bool {
        guard ready, !unreadable, !isPrivate else { return false }
        let pins = sharedPins
        guard !pins.isEmpty else { return false }
        session = TabSession(tabs: pins, selection: nil)
        save()
        return true
    }

    /// Deletes a window session when no durable pins remain, or because a person decided to, even if it is unreadable.
    func discardWindow() {
        unreadable = false
        session = TabSession(tabs: [], selection: nil)
        save()
    }

    /// Cancels background work and releases all open and sleeping pages.
    func shutdown() {
        recent = RecentOrder()
        groups.removeAll()
        landing = nil
        lifted = nil
        rowFrames.removeAll()
        draggingRow = false
        rowDrop = nil
        splitTarget = .null
        splitDivider = nil
        closures.removeAllActions()
        refreshHistory()
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        for page in pages.values {
            page.navigation.onLocation = nil
            page.close()
        }
        pages.removeAll()
        pendingVisits.removeAll()
        #if os(macOS)
            for page in settingsPages.values {
                page.onRetire = nil
                page.close()
            }
            settingsPages.removeAll()
        #endif
        #if !PLUME_STORE
            for panel in panels.values {
                panel.onClose = nil
                panel.close()
            }
            panels.removeAll()
        #endif
        for file in files.values { file.close() }
        files.removeAll()
        for task in iconWrites.values { task.cancel() }
        iconWrites.removeAll()
        loadingPictures?.cancel()
        loadingPictures = nil
        labels.removeAll()
        sleeping.removeAll()
        pictures.removeAll()
        unshownPins.removeAll()
        current = nil
        if store == nil { session = .initial }
        #if !PLUME_STORE
            ChromeTabs.shared.unregister(extensionWindow)
        #endif
        window = nil
        unreadable = false
        ready = false
    }
}

extension TabsModel {
    /// The page that the active tab shows.
    var visiblePage: PageNavigation? { current?.navigation }

    func place(of page: PageNavigation) -> (index: Int, pinned: Bool)? {
        guard !isPrivate, let id = tab(showing: page), let index = session.tabs.firstIndex(where: { $0.id == id })
        else { return nil }
        return (index, session.tabs[index].pinned)
    }

    @discardableResult func openTab(_ address: WebAddress?, selecting: Bool) -> UUID? {
        guard ready, !isPrivate, session.tabs.count < 1000 else { return nil }
        guard let address else { return add() }
        return append(address, selecting: selecting)
    }

    func holds(tab: UUID) -> Bool { session.tabs.contains { $0.id == tab } }

    func close(tab: UUID) { close(tab) }

    func show(_ page: PageNavigation) {
        if let id = tab(showing: page) { select(id) }
    }

    func close(_ page: PageNavigation) {
        if let id = tab(showing: page) { close(id) }
    }

    #if !PLUME_STORE
        func openPage(_ path: String, of extension: ChromeExtension) -> UUID? {
            guard ready, !isPrivate, session.tabs.count < 1000, let space = extensionSpace?() else { return nil }
            let panel = ChromePanel(`extension`, path: path, space: space.id, storage: space.storage, popup: false)
            return add(panel)
        }
    #endif
}
