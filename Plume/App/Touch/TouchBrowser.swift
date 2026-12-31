import Observation
import SwiftUI

/// The spaces and tabs of one window on iPhone and iPad.
///
/// It knows nothing about gestures.
@Observable final class TouchBrowser {
    /// The registry that owns every space.
    let root: WindowSessions
    /// The space on screen, or the one that private browsing covers.
    private(set) var sessions: WindowSessions
    /// The tabs on screen.
    private(set) var tabs: TabsModel { didSet { tabs.transition = transition } }
    /// The space on screen.
    private(set) var space: TouchSpace
    /// Private browsing, while it has tabs.
    private(set) var secret: PrivateSession?
    /// The tab that was just closed, while it can still come back.
    private(set) var closed: ClosedTab?
    /// The part of the window that the first page of a split takes.
    var share: CGFloat = 0.5

    /// A tab that closed a moment ago.
    struct ClosedTab {
        /// Its handle.
        let tab: TouchTab
        /// Whether it was the page on screen.
        let wasCurrent: Bool
        /// The split it was half of, and its own side.
        let partner: (tab: TouchTab, side: PaneSide)?
        /// The space it closed in.
        let space: UUID
    }

    /// Shows the change when a page opens a tab by itself.
    @ObservationIgnored var transition: ((() -> Void) -> Void)? { didSet { tabs.transition = transition } }
    @ObservationIgnored private let restores: RestoreWatch?
    /// The identity of this window in the directory of spaces.
    @ObservationIgnored let window = UUID()
    /// The identity of the private space in this window.
    @ObservationIgnored private let privateID = UUID()
    /// The ordinary space that private browsing covers.
    @ObservationIgnored private var ordinary = UUID()
    @ObservationIgnored private var kept: [UUID: (sessions: WindowSessions, tabs: TabsModel)] = [:]
    @ObservationIgnored private var handles: [UUID: TouchTab] = [:]
    @ObservationIgnored private var opening: Task<Void, Never>?

    /// Prepares the window without loading a page.
    ///
    /// - Parameters:
    ///   - root: The registry that owns every space.
    ///   - restores: Says whether saved pages wait for a decision, or `nil` to open them as usual.
    init(_ root: WindowSessions, restores: RestoreWatch? = nil) {
        self.root = root
        self.restores = restores
        sessions = root
        tabs = Self.makeTabs(root)
        let listing = root.directory.listings.first { $0.id == root.directory.initial }
        space =
            listing.map(TouchSpace.init)
            ?? TouchSpace(
                SpaceListing(SpaceDetails(id: root.directory.initial, name: String(localized: "Personal"), position: 0))
            )
    }

    isolated deinit { close() }

    private static func makeTabs(_ sessions: WindowSessions) -> TabsModel {
        TabsModel(store: sessions.windowStore, usesStartPage: true) { [services = PageServices(sessions)] restoration in
            let model = services.page(restoration)
            services.connect(model)
            return model
        }
    }

    // MARK: Opening and closing the window

    /// Brings back the tabs of this window, then the names of all spaces.
    ///
    /// - Parameters:
    ///   - id: The identity that iPad saved for the window.
    ///   - last: The space that was on screen.
    /// - Returns: The identity to save.
    func open(_ id: UUID?, last: UUID?) async -> UUID? {
        await root.finishClosing()
        guard !Task.isCancelled else { return nil }
        let owner = tabs
        let window = root.attach(id, tabs: owner)
        restores?.begin()
        await root.restore(owner, as: window, resting: restores?.asks == true)
        fill(owner)
        await root.directory.load()
        refresh()
        if let last, last != space.id, spaces.contains(where: { $0.id == last && !$0.isPrivate }) { select(last) }
        return window
    }

    /// Keeps every tab for the next window and forgets the private ones.
    func close() {
        opening?.cancel()
        endPrivate()
        root.directory.close(window)
        for (sessions, tabs) in kept.values { sessions.park(tabs) }
        kept.removeAll()
        sessions.park(tabs)
    }

    /// Adds a start page when nothing is left to show.
    private func fill(_ tabs: TabsModel) {
        if tabs.ready, tabs.session.selection == nil {
            tabs.showStartPage(); if tabs.session.selection == nil { tabs.add() }
        }
    }

    /// Follows a new name or color of the space on screen.
    func refresh() {
        guard !space.isPrivate, let listing = root.directory.listings.first(where: { $0.id == space.id }) else {
            return
        }
        let fresh = TouchSpace(listing)
        if fresh != space { space = fresh }
    }

    // MARK: Spaces

    /// The ordinary space on screen, or the one that private browsing covers.
    var ordinarySpace: TouchSpace {
        guard space.isPrivate else { return space }
        let listings = root.directory.listings
        let covered = listings.first { $0.id == ordinary } ?? listings.first { $0.id == root.directory.initial }
        return covered.map(TouchSpace.init) ?? space
    }

    /// Every space, with private browsing last.
    var spaces: [TouchSpace] { root.directory.listings.map(TouchSpace.init) + [TouchSpace(privately: privateID)] }

    /// Changes to another space of this window.
    ///
    /// - Parameter id: The space, or the private one.
    func select(_ id: UUID) {
        guard id != space.id, tabs.ready || space.isPrivate else { return }
        if id == privateID { return openPrivate() }
        guard let next = root.directory.select(id, in: window),
            let listing = root.directory.listings.first(where: { $0.id == id })
        else { return }
        enter(listing, next)
    }

    /// Shows a space whose services are ready, with the tabs this window kept for it.
    private func enter(_ listing: SpaceListing, _ next: WindowSessions) {
        let id = listing.id
        leave()
        closed = nil
        if !space.isPrivate { kept[space.id] = (sessions, tabs) }
        // A deleted space can come back through sync with the same identifier. Its old tabs must not.
        kept = kept.filter { item in root.directory.listings.contains { $0.id == item.key } }
        let old = kept.removeValue(forKey: id)
        sessions = next
        tabs = old.flatMap { $0.sessions === next ? $0.tabs : nil } ?? Self.makeTabs(next)
        space = TouchSpace(listing)
        guard !tabs.ready else { return }
        opening = Task { [tabs] in
            await next.finishClosing()
            guard !Task.isCancelled else { return }
            await next.restore(tabs, as: next.attach(nil, tabs: tabs), resting: restores?.asks == true)
            fill(tabs)
        }
    }

    /// Lets go of a space that is about to be deleted.
    ///
    /// - Parameter id: A space that isn’t on screen.
    func release(_ id: UUID) async {
        guard id != space.id, let old = kept.removeValue(forKey: id) else { return }
        handles = handles.filter { $0.value.model !== old.tabs }
        old.sessions.park(old.tabs)
        await old.sessions.finishClosing()
    }

    /// Ends what must not go on in a space that nobody sees.
    private func leave() {
        let page = tabs.current?.navigation
        page?.dismissPanels()
        for call in tabs.calls { call.endCall() }
        page?.revoke()
        page?.revokeLocation()
    }

    /// Opens a blank private tab without changing the ordinary tab list.
    ///
    /// The first private session creates its own start page during restoration.
    /// - Returns: False if the window is busy or the private session has no room.
    func newPrivateTab() -> Bool {
        guard tabs.ready else { return false }
        if let secret {
            guard secret.tabs.canShowStartPage else { return false }
            if !space.isPrivate { openPrivate() }
            return secret.tabs.showStartPage()
        }
        openPrivate()
        return true
    }

    private func openPrivate() {
        leave()
        closed = nil
        kept[space.id] = (sessions, tabs)
        ordinary = space.id
        let session = secret ?? PrivateSession(proxy: root.proxy, hardening: root.preferences?.privateHardening)
        if secret == nil {
            secret = session
            root.watch(session.downloads)
        }
        tabs = session.tabs
        space = TouchSpace(privately: privateID)
        guard !tabs.ready else { return }
        opening = Task { [tabs] in
            await tabs.restore(UUID())
            fill(tabs)
        }
    }

    /// Goes back to the space that private browsing covers.
    ///
    /// The private tabs stay.
    func leavePrivate() {
        guard space.isPrivate, let covered = root.directory.resume(ordinary, in: window) else { return }
        enter(covered.listing, covered.sessions)
    }

    /// Closes every private tab and forgets everything they stored.
    ///
    /// An ordinary space comes to the screen first, so the window never shows private browsing without its session.
    func endPrivate() {
        guard let secret else { return }
        leavePrivate()
        guard !space.isPrivate else { return }
        self.secret = nil
        // A handle keeps its list alive, and the list keeps the private website data.
        handles = handles.filter { $0.value.model !== secret.tabs }
        secret.tabs.shutdown()
        root.finish(secret.downloads)
    }

    // MARK: Tabs

    /// The handle for a tab of the list on screen.
    ///
    /// - Parameter id: The tab’s identity.
    /// - Returns: The same object for as long as the tab is in use.
    func handle(_ id: UUID) -> TouchTab {
        if let known = handles[id], known.model === tabs { return known }
        if handles.count >= handleLimit { forgetHandles() }
        let fresh = TouchTab(id: id, model: tabs)
        handles[id] = fresh
        return fresh
    }

    /// How many handles may exist before the ones of closed tabs go.
    @ObservationIgnored private var handleLimit = 200

    /// Drops the handles of closed tabs.
    ///
    /// The limit then grows with the open tabs, so a full space doesn’t look through its list for every single tab.
    private func forgetHandles() {
        var open: [ObjectIdentifier: Set<UUID>] = [:]
        handles = handles.filter { id, tab in
            let list = ObjectIdentifier(tab.model)
            let ids = open[list] ?? Set(tab.model.session.tabs.map(\.id))
            open[list] = ids
            return ids.contains(id)
        }
        handleLimit = max(200, handles.count * 2)
    }

    /// The tab on screen.
    var tab: TouchTab { handle(tabs.session.selection ?? space.id) }

    /// The open tabs, without the pins that nobody opened.
    var list: [TouchTab] {
        let selection = tabs.session.selection, open = tabs.overviewTabs.map(\.id)
        let ids = selection.map { open.contains($0) ? open : open + [$0] } ?? open
        return ids.map(handle)
    }

    /// The cards of all tabs: one for each tab, or one for both halves of a split.
    var cards: [CardGroup] {
        var items = tabs.overviewTabs
        if let selected = tabs.selected, !items.contains(where: { $0.id == selected.id }) { items.append(selected) }
        return OverviewSlot.slots(items, in: tabs).map { CardGroup(tabs: $0.tabs.map { handle($0.id) }) }
    }

    /// Where the tab on screen stands among the open ones.
    var index: Int { list.firstIndex { $0 === tab } ?? 0 }

    /// The tab that was on screen before this one.
    var last: TouchTab? {
        let partner = pair?.partner(of: tab)?.id
        return tabs.recentTabs.first { $0.id != tabs.session.selection && $0.id != partner && $0.state != .closed }.map
        { handle($0.id) }
    }

    /// Brings a tab to the screen and wakes it if it sleeps.
    ///
    /// - Parameter tab: A tab of the space on screen.
    func select(_ tab: TouchTab) { if tab.model === tabs { tabs.select(tab.id) } }

    /// Opens an address in the current empty start tab or adds a tab for it.
    ///
    /// - Parameter address: A checked destination.
    /// - Returns: False when the space is full.
    @discardableResult func addTab(_ address: WebAddress? = nil) -> Bool {
        guard tabs.ready else { return false }
        guard let address else { return tabs.showStartPage() }
        if tab.isBlank, pair == nil, tabs.acceptsPage { return tabs.visitFromStart(address) }
        guard tabs.session.tabs.count < 1000 else { return false }
        tabs.add()
        return tabs.visitFromStart(address)
    }

    /// Replaces a standalone start page only after its pin has opened.
    ///
    /// - Parameter id: The pin.
    func openPin(_ id: UUID) {
        guard tabs.tab(id)?.pinned == true else { return }
        let from = tab.id
        tabs.select(id)
        guard tabs.session.selection == id, from != id else { return }
        let replacesStart = tabs.canReturnToShelf(from)
        handle(id).returnsToStart = replacesStart
        if replacesStart { tabs.close(from) }
    }

    /// Closes a tab and remembers it for a moment.
    ///
    /// Closing the last one leaves a start page.
    ///
    /// - Parameter tab: A tab of the space on screen.
    func close(_ tab: TouchTab) {
        guard tab.model === tabs, tab.record != nil else { return }
        // Nothing private stays behind when its last tab is gone. The list itself never gets empty: it would only
        // start over with a new tab.
        if space.isPrivate, tabs.session.tabs.allSatisfy({ $0.id == tab.id }) { return endPrivate() }
        let split = pair.flatMap { $0.contains(tab) ? $0 : nil }
        let partner = split.flatMap { pair in pair.side(of: tab).map { (tab: pair[$0.other], side: $0) } }
        let wasBlank = tab.isBlank
        let wasCurrent = tab === self.tab
        tabs.close(tab.id)
        fill(tabs)
        closed =
            wasBlank || space.isPrivate
            ? nil : ClosedTab(tab: tab, wasCurrent: wasCurrent, partner: partner, space: space.id)
    }

    /// Closes every open tab and leaves a start page.
    ///
    /// The page of a pinned site closes too, even while it sleeps. Its pin stays on the shelf.
    func closeAll() {
        if space.isPrivate { return endPrivate() }
        let old = tabs.openTabs.map(\.id)
        // The start page comes first, so no sleeping tab wakes up on the way.
        tabs.showStartPage()
        let selection = tab
        tabs.closeAll(old)
        // A full space had no room for the start page before.
        if !selection.isBlank { tabs.close(selection.id) }
        fill(tabs)
        closed = nil
    }

    /// Brings the closed tab back to its place.
    func reopen() {
        guard let closed, closed.space == space.id else { return }
        self.closed = nil
        let selection = tabs.session.selection
        tabs.undoClose()
        if let partner = closed.partner, tabs.pair == nil {
            tabs.join(closed.tab.id, to: partner.tab.id, onLeft: closed.partner?.side == .first)
        } else if closed.wasCurrent {
            tabs.select(closed.tab.id)
        } else if let selection {
            tabs.select(selection)
        }
    }

    /// Closes a restored destination again, leaving a start page if it was the last tab.
    func redoClose() {
        tabs.redoClose()
        fill(tabs)
    }

    /// Lets go of the closed tab.
    func forgetClosed() { closed = nil }

    // MARK: Two pages

    /// The two tabs on screen, if there are two.
    var pair: TabSplit? {
        tabs.pair.map { TabSplit(first: handle($0.first), second: handle($0.second), share: share) }
    }

    /// The tabs that show together with one.
    ///
    /// - Parameter tab: Any tab of the space.
    /// - Returns: The tab alone, or both halves of its split.
    func group(of tab: TouchTab) -> [TouchTab] {
        guard let pair = split(of: tab) else { return [tab] }
        return [pair.first, pair.second]
    }

    /// The split that a tab belongs to, on screen or not.
    ///
    /// - Parameter tab: Any tab of the space.
    /// - Returns: Nil for a tab that stands alone.
    func split(of tab: TouchTab) -> TabSplit? {
        guard let pair = tab.model.groups[tab.id]?.pair else { return nil }
        func known(_ id: UUID) -> TouchTab {
            id == tab.id ? tab : tab.model === tabs ? handle(id) : TouchTab(id: id, model: tab.model)
        }
        return TabSplit(first: known(pair.first), second: known(pair.second), share: share)
    }

    /// Whether a tab has a website that can stand beside another one.
    ///
    /// - Parameter tab: A tab of the space.
    /// - Returns: False for a start page or a local file.
    func canSplit(_ tab: TouchTab) -> Bool { !tab.isBlank && tab.record?.transient == false }

    /// Whether another website can stand beside a tab.
    ///
    /// - Parameter tab: A tab of the space.
    /// - Returns: Also true for a start page, which holds its half until a person chooses a site there.
    func canShare(_ tab: TouchTab) -> Bool { tab.record?.transient == false }

    /// Whether a tab can take one half now.
    ///
    /// - Parameter tab: A tab of the space.
    /// - Returns: Also true for a pinned site that already stands in a split, which opens a second time.
    func canJoin(_ tab: TouchTab) -> Bool {
        canSplit(tab) && (tabs.groups[tab.id] == nil || tabs.canRepeat(tab.id))
    }

    /// The tab that takes a half: this one, or a second page of a pinned site that already stands in a split.
    ///
    /// - Parameter tab: A tab that ``canJoin(_:)`` accepts.
    /// - Returns: The same tab, unless a pinned site had to open again.
    func joining(_ tab: TouchTab) -> TouchTab { tabs.repeatPin(tab.id).map(handle) ?? tab }

    /// The half that still shows a start page, so the next chosen site belongs there.
    var waitingSide: PaneSide? {
        guard let pair else { return nil }
        return pair.first.isBlank ? .first : pair.second.isBlank ? .second : nil
    }

    /// Puts a tab on one half of the window.
    ///
    /// - Parameters:
    ///   - tab: The tab that arrives.
    ///   - side: Its half.
    ///   - other: The tab that stays.
    /// - Returns: Whether both pages are on screen.
    @discardableResult func pair(_ tab: TouchTab, on side: PaneSide, with other: TouchTab) -> Bool {
        let old = pair?.partner(of: other)
        if tabs.pair == nil { share = 0.5 } else { tabs.ungroup(other.id) }
        guard tabs.join(tab.id, to: other.id, onLeft: side == .first) else { return false }
        if let old, old.isBlank {
            // The start page only held the place.
            closed = nil
            tabs.close(old.id)
        }
        // The next choice belongs to the half that is still free.
        if other.isBlank { tabs.select(other.id) }
        return true
    }

    /// Puts the tab on screen on one half, with a start page on the other.
    ///
    /// - Parameter side: The half it takes.
    /// - Returns: Whether both are on screen.
    @discardableResult func halve(on side: PaneSide) -> Bool {
        let tab = tab
        guard pair == nil, canSplit(tab), addTab(), self.tab !== tab else { return false }
        return pair(tab, on: side, with: self.tab)
    }

    /// Separates the two tabs of a card.
    ///
    /// Both stay tabs, except a start page that only held its half for a site.
    ///
    /// - Parameter tab: Either of them.
    func ungroup(_ tab: TouchTab) {
        guard let split = split(of: tab) else { return }
        if pair?.contains(tab) == true {
            if let side = waitingSide { tabs.select(split[side.other].id) }
            return unpair()
        }
        tabs.ungroup(tab.id)
    }

    /// Leaves one page alone in the window.
    ///
    /// Both stay tabs, except a start page that only held its half for a site.
    func unpair() {
        let empty = waitingSide.flatMap { pair?[$0] }
        tabs.separate()
        guard let empty, empty !== tab else { return }
        tabs.close(empty.id)
        closed = nil
    }
}
