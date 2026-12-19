import Foundation

/// A displayed action with a verified destination independent of its title.
nonisolated struct CommandMatch: Identifiable, Equatable, Sendable {
    /// The action requested on Return.
    enum Action: Equatable, Sendable {
        /// Create an empty start page.
        case blank
        /// Select a tab by identity.
        case tab(UUID)
        /// Reveal a local match only in the same live document.
        case inside(UUID, UUID, String)
        /// Open a checked address in a fresh tab.
        case visit(WebAddress)
    }

    /// The stable key used for keyboard selection.
    let id: String
    /// A bounded, display-only name.
    let title: String
    /// The site the user will reach, when known.
    let host: String
    /// Localized source caption.
    let source: String
    /// The system symbol for the result.
    let symbol: String
    /// The action associated with the original checked value.
    let action: Action

    /// Creates the first row without contacting any service.
    ///
    /// - Parameter text: The typed line.
    /// - Returns: A blank tab, a visit or a search, or nil for rejected input.
    static func primary(_ text: String) -> Self? {
        if text.isEmpty {
            return Self(
                id: "primary", title: String(localized: "New tab"), host: "", source: "",
                symbol: "plus", action: .blank)
        }
        guard let site = AddressInput.destination(text) else { return nil }
        let search = site == AddressInput.googleSearch(text)
        return Self(
            id: "primary", title: text, host: site.authority,
            source: search ? String(localized: "Search Google") : String(localized: "Open"),
            symbol: search ? "magnifyingglass" : "globe", action: .visit(site))
    }
}
