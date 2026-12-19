import Foundation
import Observation

/// Holds a stable order until Control is released or the window loses focus.
@Observable final class RecentCycle {
    /// The current switcher order, empty outside a cycle.
    private(set) var items: [Tab] = []
    /// The highlighted tab's offset in that order.
    private(set) var index = 0

    /// Moves without loading a page or changing selection.
    ///
    /// - Parameters:
    ///   - tabs: The active window.
    ///   - backward: Whether Shift is held.
    func step(_ tabs: TabsModel, backward: Bool) {
        if items.isEmpty {
            let open = tabs.recentTabs
            guard open.count > 1 else { return }
            items = open
        }
        index = (index + items.count + (backward ? -1 : 1)) % items.count
    }

    /// Ends a cycle without changing the window.
    func cancel() {
        items = []
        index = 0
    }

    /// Opens the chosen tab only if it is still available here.
    ///
    /// - Parameters:
    ///   - tabs: The active window.
    ///   - id: A clicked card or nil to use the keyboard cursor.
    func finish(_ tabs: TabsModel, choosing id: UUID? = nil) {
        guard items.indices.contains(index) else { return }
        let target = id ?? items[index].id
        cancel()
        if tabs.session.tabs.contains(where: { $0.id == target && $0.state != .closed }) {
            tabs.select(target)
        }
    }
}
