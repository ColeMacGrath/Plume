import Foundation

/// One window’s choice of a fixed sidebar or a temporary panel over the page.
struct SidebarPresentation {
    /// The interval that distinguishes a deliberate pause from crossing the edge.
    static let dwell = Duration.milliseconds(35)

    /// Whether this window has a fixed sidebar.
    private(set) var fixed = true
    /// Whether the temporary panel has opened.
    private(set) var floating = false
    /// Whether the pointer is still waiting at the edge.
    private(set) var waiting = false
    /// Whether keyboard input is keeping the temporary panel open.
    private(set) var focused = false
    /// Whether the pointer is in the area that will contain the panel.
    private(set) var inside = false

    /// Creates the initial presentation for a browser window.
    ///
    /// - Parameter fixed: Whether the sidebar starts beside the document.
    init(fixed: Bool = true) {
        self.fixed = fixed
    }

    /// Whether the window controls and sidebar should be reachable.
    var visible: Bool { fixed || floating }

    /// Changes the fixed column and clears any temporary reveal.
    mutating func toggle() {
        fixed.toggle()
        reset()
    }

    /// Records entry or exit, cancelling a previous pause immediately.
    ///
    /// - Parameter entered: Whether the pointer is over the narrow reveal area.
    mutating func edge(_ entered: Bool) {
        waiting = entered && !visible
        // The edge lies inside the panel even if hiding it cleared the earlier entry.
        if waiting { inside = true }
    }

    /// Keeps the panel open while travelling between controls.
    ///
    /// - Parameter entered: Whether the pointer is within the full temporary panel.
    mutating func panel(_ entered: Bool) {
        inside = entered
        if !entered {
            waiting = false
            if !focused { floating = false }
        }
    }

    /// Completes a pause only if the pointer stayed in the edge.
    mutating func reveal() {
        guard waiting, inside, !fixed else { return }
        waiting = false
        floating = true
    }

    /// Keeps address and tab selection accessible without a pointer.
    ///
    /// - Parameter editing: Whether a sidebar control has keyboard focus.
    mutating func focus(_ editing: Bool) {
        focused = editing
        waiting = false
        if !fixed { floating = editing || (inside && floating) }
    }

    /// Discards temporary presentation when the window stops receiving input.
    mutating func reset() {
        floating = false
        waiting = false
        focused = false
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
