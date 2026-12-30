import Foundation

/// One window’s sidebar: a full column, a rail of icons, or nothing, with a temporary full panel over the page.
struct SidebarPresentation: Equatable {
    /// The interval that distinguishes a deliberate pause from crossing the edge.
    static let dwell = Duration.milliseconds(35)

    /// The size this window was given, which a narrow window may not have room for.
    private(set) var size = SidebarSize.full
    /// The size that Show Sidebar brings back.
    private(set) var last = SidebarSize.full
    /// Whether the full column leaves too little room for the page.
    private(set) var crowded = false
    /// Whether the temporary panel has opened.
    private(set) var floating = false
    /// Whether the pointer is still waiting at the edge.
    private(set) var waiting = false
    /// Whether keyboard input is keeping the temporary panel open.
    private(set) var focused = false
    /// Whether a tab’s card beside the panel is keeping it open.
    private(set) var held = false
    /// Whether the Downloads popover is anchored to the floating panel.
    private(set) var downloadsOpen = false
    /// Whether site information or the space chooser needs the panel as its anchor.
    private(set) var popoverOpen = false
    /// Whether the pointer is in the area that will contain the panel.
    private(set) var inside = false

    /// Creates the initial presentation for a browser window.
    ///
    /// - Parameter fixed: Whether the sidebar starts beside the document.
    init(fixed: Bool = true) {
        size = fixed ? .full : .hidden
    }

    /// The size on screen.
    ///
    /// A crowded window shows the rail until there is room again.
    var shown: SidebarSize { size == .full && crowded ? .rail : size }

    /// Whether this window reserves a column beside the page.
    var fixed: Bool { size != .hidden }

    /// Whether the full sidebar can only appear over the page.
    var temporary: Bool { shown != .full }

    /// Whether the address and the tab names are on screen.
    var expanded: Bool { shown == .full || floating }

    /// Whether the window controls and sidebar should be reachable.
    var visible: Bool { fixed || floating }

    /// Makes the full sidebar fit before someone asks for it in a small window.
    ///
    /// - Parameter width: The window’s full width.
    mutating func makeRoom(_ width: SidebarWidth) {
        if width.crowded { width.set(width.limit) }
        crowded = width.crowded
    }

    /// Hides the column, or brings back the last visible one.
    ///
    /// The panel that floats over the page is always full, so using it never decides the size that stays. From the
    /// rail, it gives way to the rail again.
    mutating func toggle() {
        if floating, fixed {
            reset()
        } else {
            choose(fixed ? .hidden : last)
        }
    }

    /// Changes between the full sidebar and the rail.
    ///
    /// - Parameter width: The window’s full width, which shrinks when a small window has no room for it.
    mutating func flip(_ width: SidebarWidth) {
        // Making room can already show the full sidebar, so decide first.
        let next = shown == .full ? SidebarSize.rail : .full
        if next == .full { makeRoom(width) }
        choose(next)
    }

    /// Uses one size and clears any temporary reveal.
    ///
    /// - Parameter next: The new size.
    mutating func choose(_ next: SidebarSize) {
        size = next
        if next != .hidden { last = next }
        reset()
    }

    /// Restores a window’s own choice, or the one a new window inherits.
    ///
    /// - Parameter choice: A validated choice.
    mutating func restore(_ choice: SidebarChoice) {
        size = choice.size
        last = choice.last
        reset()
    }

    /// Moves between sizes while the edge is dragged.
    ///
    /// - Parameter edge: The distance from the window’s leading side, in points.
    /// - Returns: Whether the size changed.
    mutating func drag(to edge: CGFloat) -> Bool {
        guard !floating else { return false }
        let next = shown.dragged(to: edge)
        guard next != shown else { return false }
        // The width under the pointer always fits, so a crowded window has room for this one.
        crowded = false
        choose(next)
        return true
    }

    /// Moves the edge by one keyboard step, stopping at the narrowest full width before the next size.
    ///
    /// - Parameters:
    ///   - step: A signed distance in points.
    ///   - width: The window’s full width, which changes only for a full sidebar.
    mutating func nudge(_ step: CGFloat, width: SidebarWidth) {
        let narrowest = Theme.sidebarRange.lowerBound
        if expanded {
            if step < 0, width.resting <= narrowest {
                if !floating { choose(.rail) }
            } else {
                width.set(min(width.resting + step, width.limit))
            }
        } else if step < 0 {
            choose(.hidden)
        } else {
            width.set(narrowest)
            crowded = width.crowded
            choose(.full)
        }
    }

    /// Shows the rail while the window has no room for the full column.
    ///
    /// - Parameter value: Whether the chosen width leaves too little of the page.
    mutating func crowd(_ value: Bool) {
        guard crowded != value else { return }
        crowded = value
        if shown == .full { reset() }
    }

    /// Records entry or exit, cancelling a previous pause immediately.
    ///
    /// - Parameter entered: Whether the pointer is over the narrow reveal area.
    mutating func edge(_ entered: Bool) {
        waiting = entered && !visible
        // The edge lies inside the panel even if hiding it cleared the earlier entry.
        if waiting { inside = true }
    }

    /// Tracks the pointer even while a popover keeps the panel open.
    ///
    /// - Parameter entered: Whether the pointer is within the full temporary panel.
    mutating func panel(_ entered: Bool) {
        inside = entered
        if !entered {
            waiting = false
            hideIfIdle()
        }
    }

    /// Keeps the panel open while the pointer travels to a tab’s card beside it.
    ///
    /// - Parameter value: Whether the card is on screen.
    mutating func hold(_ value: Bool) {
        held = value && floating
        hideIfIdle()
    }

    /// Keeps the floating panel in place while the pointer moves into Downloads.
    ///
    /// - Parameter open: Whether the sidebar button is presenting its popover.
    mutating func showDownloads(_ open: Bool) {
        downloadsOpen = open && floating
        hideIfIdle()
    }

    private mutating func hideIfIdle() {
        if !inside, !focused, !held, !downloadsOpen, !popoverOpen { floating = false }
    }

    /// Completes a pause only if the pointer stayed in the edge.
    mutating func reveal() {
        guard waiting, inside, !fixed else { return }
        waiting = false
        floating = true
    }

    /// Opens the full panel over the page after a click in the rail, until the pointer leaves it.
    mutating func peek() {
        guard temporary else { return }
        inside = true
        floating = true
    }

    /// Keeps the anchor visible independently of focus, including when a shortcut opens site information.
    ///
    /// - Parameter open: Whether site information or the space chooser is presented.
    mutating func showPopover(_ open: Bool) {
        guard temporary else { return }
        popoverOpen = open
        if open {
            waiting = false
            floating = true
        }
        hideIfIdle()
    }

    /// Releases keyboard focus without letting a click in the hidden sidebar turn hover into a keyboard request.
    ///
    /// - Parameter active: Whether the tab list or address field received focus.
    mutating func controlFocus(_ active: Bool) {
        guard fixed || (focused && !active) else { return }
        focus(active)
    }

    /// Reveals the panel for a keyboard command and respects open cards and popovers when focus leaves.
    ///
    /// - Parameter editing: Whether a sidebar control has keyboard focus.
    mutating func focus(_ editing: Bool) {
        focused = editing
        waiting = false
        if temporary && editing { floating = true }
        hideIfIdle()
    }

    /// Discards temporary presentation when the window stops receiving input.
    mutating func reset() {
        floating = false
        waiting = false
        focused = false
        held = false
        downloadsOpen = false
        popoverOpen = false
        inside = false
    }
}

/// The parts of a committed page that affect its displayed identity.
struct SidebarOrigin: Equatable {
    private let authority: String
    private let scheme: String?
    private let secure: Bool

    /// Creates an identity for a committed website, ignoring path, title and typed text.
    ///
    /// - Parameter location: The displayed document. Local and uncommitted pages have no origin.
    init?(_ location: PageLocation) {
        guard case .web(let address, let trusted) = location else { return nil }
        authority = address.authority
        scheme = address.url.scheme?.lowercased()
        secure = trusted
    }
}
