import CoreGraphics
import Foundation

/// The identity and current destination of a tab, independent of its page.
nonisolated struct Tab: Identifiable, Equatable, Sendable {
    /// The lifetime of the page belonging to this tab.
    enum State: Equatable, Sendable {
        /// The tab is open, including a native start page.
        case open
        /// The page was released and can be restored.
        case asleep
        /// The tab retains only a pin and destination.
        case closed
    }

    /// A stable identifier within one window.
    ///
    /// The windows of a space use the same one for a shared pin.
    var id = UUID()
    /// The last committed website, or nil for a new tab or local content.
    var address: WebAddress?
    #if os(macOS)
        /// The provider of a transient settings tab, excluded from restorable sessions.
        var settings: BrowserAddon?
    #endif
    /// Identifies an in-memory file tab without storing a path or read grant here.
    var localFile = false
    #if !PLUME_STORE
        /// Identifies a tab that shows a page from inside a Chrome extension.
        var extensionPage = false
    #endif
    /// Whether this tab belongs only to its current window and cannot be pinned or restored.
    var transient: Bool {
        #if !PLUME_STORE
            if extensionPage { return true }
        #endif
        #if os(macOS)
            if settings != nil { return true }
        #endif
        return localFile
    }
    /// The root tab of a related group for this window session.
    var parent: UUID?
    /// Whether the tab survives an explicit close.
    var pinned = false
    /// The original pin while a live page is away from its saved destination.
    var pinHome: WebAddress?
    /// The destination to save locally, sync or reopen after closing the page.
    var savedAddress: WebAddress? { pinned ? pinHome ?? address : address }
    /// The display name captured at pin time, independent of subsequent page titles.
    var pinTitle: String?
    /// Only names entered through Edit Pin travel to other Macs.
    var customName: String?
    /// Independent of automatic icon updates and never taken from page content.
    var artwork: PinArtwork?

    /// The fixed pin name, using the original site for older pins and those received from another Mac.
    @MainActor var pinCaption: String? {
        guard pinned else { return nil }
        return customName ?? pinTitle ?? savedAddress.map { PageDecoration.caption(title: nil, site: $0.authority) }
    }

    /// Bounds a local pin label and strips control characters on both save and restore.
    ///
    /// - Parameter text: Untrusted display text, possibly from an older local archive.
    /// - Returns: A single line of up to 64 Unicode scalars, or nil for a missing or blank title.
    static func cleanPinTitle(_ text: String?) -> String? {
        guard let text else { return nil }
        let invalid = CharacterSet.controlCharacters.union(.newlines)
        var line = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(64) where !invalid.contains(scalar) && !scalar.properties.isBidiControl
        {
            line.append(scalar)
        }
        let name = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Checks an address typed for a pin, without searching or contacting a server.
    ///
    /// - Parameter text: The line from the pin editor.
    /// - Returns: A checked HTTPS address without tracking fields, or nil for anything else, such as a search.
    static func pinDestination(_ text: String) -> WebAddress? {
        guard let checked = AddressInput.destination(text, search: { _ in nil }), checked.url.scheme == "https" else {
            return nil
        }
        // A pin keeps only the secure address, never the plain one it may have been typed as.
        return WebAddress(checked.url)
    }

    /// A redrawn icon for this ordinary HTTPS pin, absent for transient destinations.
    var pinIcon: Data?

    /// Whether every ordinary window of the space shows this pin.
    ///
    /// Only a secure address does. Anything else stays in its window and ends with it.
    var isShared: Bool { pinned && !transient && savedAddress?.url.scheme == "https" }

    /// Whether the person gave this pin its own name or picture.
    private var isCustom: Bool { customName != nil || artwork != nil }

    /// Joins this pin with one for the same address from another window.
    ///
    /// Every device keeps the same one of the two. Otherwise two devices could each remove the other’s through iCloud.
    ///
    /// - Parameter other: A closed pin of another window.
    /// - Returns: The pin to keep, or `nil` when both were changed by hand in different ways.
    func joined(with other: Self) -> Self? {
        guard address == other.address else { return nil }
        let isFirst: Bool
        if isCustom == other.isCustom {
            guard customName == other.customName, PinArtwork.sameChoice(artwork, other.artwork) else { return nil }
            isFirst = id.uuidString < other.id.uuidString
        } else {
            isFirst = isCustom
        }
        var kept = isFirst ? self : other
        let gone = isFirst ? other : self
        kept.artwork = kept.artwork?.preferringDetail(from: gone.artwork)
        kept.pinTitle = kept.pinTitle ?? gone.pinTitle
        kept.pinIcon = kept.pinIcon ?? gone.pinIcon
        return kept
    }

    /// Turns a pin into an ordinary tab that stays on its page.
    mutating func unpin() {
        pinned = false
        pinHome = nil
        pinTitle = nil
        pinIcon = nil
        customName = nil
        artwork = nil
    }

    /// Whether automatic sleep is disabled.
    var keepAwake = false
    /// The current lifetime of this tab.
    var state = State.open
    /// When this page last left the foreground, or nil for older saved tabs.
    var inactiveSince: Date?

    /// Determines whether a dormant destination can leave the sidebar.
    ///
    /// - Parameters:
    ///   - days: An explicit inactivity interval or zero to keep every tab.
    ///   - now: The current activation time.
    /// - Returns: True for an old, ordinary sleeping link without query or fragment.
    func archivable(days: Int, now: Date) -> Bool {
        guard [7, 14, 30, 90].contains(days), state == .asleep, !pinned, !keepAwake,
            let inactiveSince, inactiveSince >= .distantPast,
            now.timeIntervalSince(inactiveSince) >= Double(days) * 86400,
            let url = address?.url, url.scheme == "https", url.query() == nil, url.fragment() == nil
        else { return false }
        return true
    }
}

/// A temporary copy of a sidebar label that follows a local drag across its own window.
nonisolated struct LiftedTab {
    /// The source row.
    let id: UUID
    /// The row's display name, separate from website identity.
    let caption: String
    /// The host for the fallback icon, without a path or query.
    let site: String?
    /// The pointer in window coordinates.
    let point: CGPoint
    /// The final pane bounds once a drop succeeds.
    var target: CGRect?
}

/// The proposed side of a local tab drop, valid only while the original page remains selected.
nonisolated struct SplitLanding: Equatable {
    /// The tab being dragged.
    let source: UUID
    /// The tab that was active when the drag entered the page, or nil on the start page of a fresh window.
    let base: UUID?
    /// The position where the pointer entered this half, in document coordinates.
    let point: CGPoint
    /// Whether the dragged page will take the left half.
    let leading: Bool

    /// Resolves a point over the document without exporting any tab data.
    ///
    /// - Parameters:
    ///   - source: The tab in the sidebar.
    ///   - base: The current document.
    ///   - point: The current position in window coordinates.
    ///   - frame: The visible document rectangle in the same coordinates.
    ///   - divider: The measured divider position, or nil for the first drop.
    init?(source: UUID, base: UUID?, point: CGPoint, frame: CGRect, divider: CGFloat? = nil) {
        guard !frame.isEmpty, frame.contains(point) else { return nil }
        self.source = source
        self.base = base
        self.point = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
        leading = point.x < (divider ?? frame.midX)
    }
}

/// One sidebar block, positioned at its earliest member without rewriting the tab session.
nonisolated struct SidebarBlock: Identifiable {
    /// The first member in the underlying list.
    let index: Int
    /// The stable row used for scrolling and reordering.
    let id: UUID
    /// The second member’s original position, if both sides are occupied.
    let other: Int?
    /// The split layout, absent for a regular tab.
    let group: TabGroup?
}

/// The insertion edge or group under a local drag.
nonisolated struct SidebarDrop: Equatable {
    /// The visible block receiving this drop.
    let target: UUID
    /// The position inside that block.
    let zone: Zone

    /// How a drop will affect the list.
    enum Zone {
        /// Insert above the block.
        case before
        /// Create or fill a split.
        case join
        /// Insert below the block.
        case after
    }
}

/// A window-local split that can wait for a second tab while other groups are in use.
nonisolated struct TabGroup: Equatable {
    /// The tab that owns the group until separation.
    let anchor: UUID
    /// The explicitly dropped second tab, absent while the other side is empty.
    var partner: UUID?
    /// Whether the original tab is on the left.
    var anchorLeft: Bool

    /// The two pages in visual order, or nil for an unfinished group.
    var pair: TabPair? {
        guard let partner else { return nil }
        return anchorLeft ? TabPair(first: anchor, second: partner) : TabPair(first: partner, second: anchor)
    }
}

/// Two stable tab identities, independent of which page currently owns the address.
nonisolated struct TabPair: Equatable {
    /// The leading document.
    let first: UUID
    /// The trailing document.
    let second: UUID

    /// Resolves the opposite pane without accepting identifiers from another window.
    ///
    /// - Parameter id: A candidate tab.
    /// - Returns: The other tab or nil for an unrelated identity.
    func other(_ id: UUID) -> UUID? {
        if id == first { return second }
        return id == second ? first : nil
    }
}

/// The validated ordinary tabs and selection for a single window.
nonisolated struct TabSession: Sendable, Equatable {
    /// The tabs in display order.
    var tabs: [Tab]
    /// The tab to show, or nil when all pins are closed.
    var selection: UUID?

    /// A snapshot without temporary documents or their selection.
    var restorable: Self {
        let retained = tabs.filter { !$0.transient }
        let chosen = retained.first { $0.id == selection } ?? retained.first { $0.state != .closed }
        return Self(tabs: retained, selection: chosen?.id)
    }

    /// The most tabs that one window holds and storage accepts.
    static let limit = 1000

    /// The shared pins as a closed window keeps them, in sidebar order.
    var closedPins: [Tab] {
        tabs.filter(\.isShared).map { tab in
            Tab(
                id: tab.id, address: tab.savedAddress, pinned: true, pinTitle: tab.pinTitle,
                customName: tab.customName, artwork: tab.artwork, pinIcon: tab.pinIcon, state: .closed)
        }
    }

    /// Shows the pins of the space in this window without opening, waking or moving a page.
    ///
    /// Whether a pin is open belongs to each window. An open pin that is gone from the list stays as an ordinary tab.
    ///
    /// - Parameter pins: The closed pins of the space in sidebar order.
    /// - Returns: The new list with the same selection, and the pins that a full window has no room for.
    func mirroring(_ pins: [Tab]) -> (session: Self, left: [Tab]) {
        let mine = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0) })
        let shared = Set(pins.map(\.id))
        var others: [Tab] = []
        var released: [Tab] = []
        var gone = Set<UUID>()
        for var tab in tabs where !shared.contains(tab.id) {
            if !tab.isShared {
                others.append(tab)
            } else if tab.state == .closed {
                gone.insert(tab.id)
            } else {
                tab.unpin()
                released.append(tab)
            }
        }
        others += released
        if !gone.isEmpty {
            for index in others.indices where others[index].parent.map(gone.contains) == true {
                others[index].parent = nil
            }
        }
        var room = Self.limit - others.count - shared.intersection(mine.keys).count
        var shown: [Tab] = []
        var left: [Tab] = []
        for pin in pins {
            guard let own = mine[pin.id] else {
                if room > 0 { shown.append(pin) } else { left.append(pin) }
                room -= 1
                continue
            }
            var tab = pin
            tab.artwork = pin.artwork?.preferringDetail(from: own.artwork)
            tab.keepAwake = own.keepAwake
            tab.inactiveSince = own.inactiveSince
            if own.state != .closed {
                tab.address = own.address
                tab.pinHome = own.address == pin.address ? nil : pin.address
                tab.state = own.state
            }
            shown.append(tab)
        }
        return (Self(tabs: shown + others, selection: selection), left)
    }

    /// Joins the pins of windows that each kept their own list.
    ///
    /// The same address pinned in two windows becomes one pin. Two pins for one address in the same window stay.
    ///
    /// - Parameter windows: The saved windows of one space, starting with the one whose order counts.
    /// - Returns: Closed pins in sidebar order.
    /// - Throws: ``LocalStorage/Failure/invalid`` when they don’t fit in one window.
    static func merging(_ windows: [Self]) throws -> [Tab] {
        var pins: [Tab] = []
        for window in windows {
            var earlier = Array(pins.indices)
            for pin in window.closedPins where !pins.contains(where: { $0.id == pin.id }) {
                if let match = earlier.firstIndex(where: { pins[$0].joined(with: pin) != nil }),
                    let kept = pins[earlier[match]].joined(with: pin)
                {
                    pins[earlier.remove(at: match)] = kept
                } else {
                    pins.append(pin)
                }
            }
        }
        guard pins.count <= limit else { throw LocalStorage.Failure.invalid }
        return pins
    }

    /// Creates a session containing one new tab.
    static var initial: Self {
        let tab = Tab()
        return Self(tabs: [tab], selection: tab.id)
    }
}
