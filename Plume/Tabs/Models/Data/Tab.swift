import Foundation

/// The identity and current destination of a tab, independent of its page.
nonisolated struct Tab: Identifiable, Equatable, Sendable {
    /// The lifetime of the page belonging to this tab.
    enum State: Equatable, Sendable {
        /// The tab has a live page.
        case open
        /// The page was released and can be restored.
        case asleep
        /// The tab retains only a pin and destination.
        case closed
    }

    /// A stable identifier scoped to one window.
    var id = UUID()
    /// The last committed website, or nil for the offline article.
    var address: WebAddress?
    /// The root tab of a related group for this window session.
    var parent: UUID?
    /// Whether the tab survives an explicit close.
    var pinned = false
    /// Whether automatic sleep is disabled.
    var keepAwake = false
    /// The current lifetime of this tab.
    var state = State.open
}

/// The validated ordinary tabs and selection for a single window.
nonisolated struct TabSession: Sendable, Equatable {
    /// The tabs in display order.
    var tabs: [Tab]
    /// The tab to show, or nil when all pins are closed.
    var selection: UUID?

    /// Creates a session containing only the initial article.
    static var initial: Self {
        let tab = Tab()
        return Self(tabs: [tab], selection: tab.id)
    }
}
