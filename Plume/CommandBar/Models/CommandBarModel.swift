import Foundation
import Observation

/// Keeps keyboard selection stable while local and remote results arrive independently.
@Observable final class CommandBarModel {
    /// Whether the field is isolated from address submission and remote suggestions.
    private(set) var pageText = false
    /// Whether a local search is pending.
    var searching = false

    /// Changes scope without carrying a local phrase into web suggestions.
    func toggleScope() {
        pageText.toggle()
        searching = false
        text = ""
        local = []
        remote = []
        selected = "primary"
        movedSelection = false
    }

    /// The user edit, never filled from a selected row.
    var text = "" {
        didSet {
            guard oldValue != text else { return }
            local = []
            remote = []
            selected = "primary"
            movedSelection = false
        }
    }
    /// The current selection key.
    var selected = "primary"
    private var movedSelection = false
    /// Local results from this space.
    var local: [CommandMatch] = []
    /// Completions for the last eligible phrase.
    private(set) var remote: [CommandMatch] = []
    /// The trimmed input, bounded before any local index lookup.
    var phrase: String { text.utf8.count <= WebAddress.limit ? text.trimmingCharacters(in: .whitespaces) : "" }

    /// Visible rows in priority order, limited to fit small windows.
    var rows: [CommandMatch] {
        if pageText {
            let index = local.firstIndex { $0.id == selected } ?? 0
            return Array(local.dropFirst(index / 6 * 6).prefix(6))
        }
        guard text.utf8.count <= WebAddress.limit, let primary = CommandMatch.primary(phrase) else { return [] }
        return [primary] + local.prefix(4) + remote.prefix(5 - min(local.count, 4))
    }

    /// Moves the highlight without replacing the draft.
    ///
    /// - Parameter delta: One step in either direction.
    /// - Returns: Whether the key was consumed.
    func move(_ delta: Int) -> Bool {
        let items = pageText ? local : rows
        guard !items.isEmpty else { return true }
        let i = items.firstIndex { $0.id == selected } ?? 0
        selected = items[(i + delta + items.count) % items.count].id
        movedSelection = true
        return true
    }

    /// Accepts current local results without overriding keyboard movement or selecting a stale query.
    ///
    /// - Parameters:
    ///   - results: Ranked matches for this input.
    ///   - query: The phrase used for the lookup.
    func installLocal(_ results: [CommandMatch], for query: String) {
        guard !pageText, phrase == query else { return }
        local = results
        if movedSelection {
            repairSelection()
        } else {
            selected = results.first(where: { $0.preferred && $0.origin != .other })?.id ?? "primary"
        }
    }

    /// Starts a delayed lookup solely for eligible ordinary searches.
    ///
    /// - Parameters:
    ///   - service: An isolated transport, absent in private browsing.
    ///   - isAllowed: Reads the choice for this window. It counts now, before anything is sent and before anything is
    ///     shown, because another window can take it back in between.
    func complete(service: (any SearchSuggestions)?, isAllowed: () -> Bool) async {
        remote = []
        repairSelection()
        let query = phrase
        func isWanted() -> Bool {
            !pageText && SearchProviders.shared.choice == "g" && isAllowed() && phrase == query && !Task.isCancelled
        }
        guard let service, isWanted(), GoogleSuggestions.request(query) != nil else { return }
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        guard isWanted() else { return }
        let values = await service.suggestions(for: query)
        guard isWanted() else { return }
        remote = values.prefix(3).compactMap { value in
            guard let site = AddressInput.googleSearch(value) else { return nil }
            return CommandMatch(
                id: "suggestion-" + value, title: value, host: site.authority,
                source: String(localized: "Suggestion"), symbol: "magnifyingglass", action: .visit(site))
        }
        repairSelection()
    }

    /// Returns to the typed action when the highlighted row is gone, so Return always does something.
    private func repairSelection() {
        if !pageText, !rows.contains(where: { $0.id == selected }) { selected = "primary" }
    }
}
