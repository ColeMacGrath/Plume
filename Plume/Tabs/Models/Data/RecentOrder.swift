import Foundation

/// The order in which tabs in one window were selected, never restored from disk.
struct RecentOrder {
    private var ids: [UUID] = []

    /// Places a visited tab at the front.
    ///
    /// - Parameter id: The selected tab.
    mutating func visit(_ id: UUID) {
        if ids.first == id { return }
        remove(id)
        ids.insert(id, at: 0)
    }

    /// Drops a closed tab, even when its pin is retained.
    ///
    /// - Parameter id: The departing tab.
    mutating func remove(_ id: UUID) { ids.removeAll { $0 == id } }

    /// Fills the remaining positions with restored but unvisited tabs.
    ///
    /// - Parameter session: Current tabs in sidebar order.
    /// - Returns: Selectable tabs in most-recent-first order.
    func ordered(_ session: TabSession) -> [Tab] {
        let open = session.tabs.filter { $0.state != .closed }
        var remaining = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0) })
        var result = ids.compactMap { remaining.removeValue(forKey: $0) }
        result.append(contentsOf: open.filter { remaining[$0.id] != nil })
        return result
    }
}
