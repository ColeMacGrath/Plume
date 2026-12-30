import Foundation

/// A proxy rule on its way into the list, bound to the server or restriction it names.
///
/// A place in the menu isn’t enough. It means something else once a server before it is removed.
nonisolated struct ProxyRuleDraft: Equatable {
    /// The typed domains, addresses and ranges.
    var patterns = ""
    /// What the rules will do, or nil until there is something to choose from.
    private(set) var action: ProxyRuleAction?
    private var isChosen = false

    /// Keeps an explicit choice, whatever happens to the servers.
    ///
    /// - Parameter action: The chosen row.
    mutating func choose(_ action: ProxyRuleAction) {
        self.action = action
        isChosen = true
    }

    /// Offers the first server until the person chooses for themselves.
    ///
    /// - Parameter endpoints: The servers in menu order.
    mutating func suggest(from endpoints: [ProxyEndpoint]) {
        guard !isChosen, action == nil || action == .block else { return }
        action = endpoints.first.map { .proxy($0.id) } ?? .block
    }

    /// Whether the rules can still do what they say.
    ///
    /// - Parameter endpoints: The current servers.
    /// - Returns: False after the named server was removed. The person then chooses again.
    func isValid(among endpoints: [ProxyEndpoint]) -> Bool {
        switch action {
        case .proxy(let id): endpoints.contains { $0.id == id }
        case .block, .direct: true
        case nil: false
        }
    }

    /// Empties the field after the rules were added, unless it holds something new by then.
    ///
    /// - Parameter added: The text that was added.
    mutating func finish(_ added: String) { if patterns == added { patterns = "" } }
}
