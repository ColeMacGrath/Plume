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

    /// A stable identifier scoped to one window.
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

    /// Installs closed pins without replacing or waking a tab that is open.
    ///
    /// - Parameters:
    ///   - incoming: The validated replacement in sidebar order.
    ///   - managed: Existing pin identities eligible for synchronization.
    /// - Returns: The new order with the same selection.
    /// - Throws: A conflicting change or size error.
    func receiving(_ incoming: [Tab], replacing managed: Set<UUID>) throws -> Self {
        guard incoming.allSatisfy({ $0.pinned && $0.state == .closed && $0.address?.url.scheme == "https" }) else {
            throw LocalStorage.Failure.invalid
        }
        let existing = tabs.filter { managed.contains($0.id) }
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        let requested = Set(incoming.map(\.id))
        guard requested.count == incoming.count, existing.allSatisfy(\.pinned) else {
            throw LocalStorage.Failure.invalid
        }
        var rest = tabs.filter { !managed.contains($0.id) }
        guard !rest.contains(where: { requested.contains($0.id) }) else { throw LocalStorage.Failure.invalid }
        var pins: [Tab] = []
        for pin in incoming {
            if var tab = byID[pin.id], tab.state != .closed || tab.savedAddress == pin.address {
                if tab.savedAddress != pin.address {
                    // Another device changed the address. The page that is open here stays where it is.
                    if tab.savedAddress?.authority != pin.address?.authority { tab.pinTitle = nil }
                    tab.pinHome = tab.address == pin.address ? nil : pin.address
                    tab.pinIcon = nil
                }
                tab.customName = pin.customName
                if tab.artwork != pin.artwork { tab.artwork = pin.artwork }
                pins.append(tab)
            } else {
                pins.append(pin)
            }
        }
        for var tab in existing where !requested.contains(tab.id) && tab.state != .closed {
            tab.pinned = false
            tab.pinHome = nil
            tab.pinTitle = nil
            tab.pinIcon = nil
            tab.customName = nil
            tab.artwork = nil
            rest.append(tab)
        }
        guard pins.count + rest.count <= 1000 else { throw LocalStorage.Failure.invalid }
        return Self(tabs: pins + rest, selection: selection)
    }

    /// Creates a session containing one new tab.
    static var initial: Self {
        let tab = Tab()
        return Self(tabs: [tab], selection: tab.id)
    }
}
