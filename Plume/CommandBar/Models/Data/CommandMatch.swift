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

    /// The source of a local result, independent of its translated caption.
    enum Origin: Equatable, Sendable {
        /// A typed action, ordinary tab, page text, visit history or suggestion.
        case other
        /// A destination saved in a pin.
        case pin
        /// A destination saved in the ordinary library.
        case bookmark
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
    /// Whether this result is a saved destination eligible for a strong match.
    var origin = Origin.other
    /// Whether the current local lookup found this to be its unique strongest saved destination.
    var preferred = false

    /// Scores a saved name or the first meaningful host label against a confirmed search phrase.
    ///
    /// - Parameter phrase: A normalized search phrase, never a typed address.
    /// - Returns: Zero for a weak match, one for a substantial prefix, or two for an exact match.
    func savedStrength(for phrase: String) -> Int {
        guard origin != .other, phrase.count >= 3 else { return 0 }
        let name = Self.normalized(title)
        let authority = host.lowercased()
        let domain = authority.hasPrefix("www.") ? String(authority.dropFirst(4)) : authority
        let firstLabel = domain.prefix { $0 != "." && $0 != ":" }
        let label = Self.normalized(String(firstLabel))
        if name == phrase || label == phrase { return 2 }
        if phrase.count >= 4 && (name.hasPrefix(phrase) || label.hasPrefix(phrase)) { return 1 }
        return 0
    }

    /// Returns a normalized phrase for saved-name comparisons.
    ///
    /// - Parameter text: The visible text, including possible whitespace.
    /// - Returns: A case, accent and width folded string with single spaces between words.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Creates the first row without contacting any service.
    ///
    /// - Parameter text: The typed line.
    /// - Returns: A blank tab, a visit or a search, or nil for rejected input.
    @MainActor static func primary(_ text: String) -> Self? {
        if text.isEmpty {
            return Self(
                id: "primary", title: String(localized: "New tab"), host: "", source: "",
                symbol: "plus", action: .blank)
        }
        guard let (site, search) = SearchProviders.shared.resolve(text) else { return nil }
        return Self(
            id: "primary", title: text, host: site.authority,
            source: search ? String(localized: "Search") : String(localized: "Open address"),
            symbol: search ? "magnifyingglass" : "globe", action: .visit(site))
    }
}

#if DEBUG
    extension CommandMatch {
        /// A tab found by typing, for previews.
        ///
        /// - Parameters:
        ///   - title: The title that the page chose.
        ///   - host: Its site.
        /// - Returns: A result that opens nothing.
        static func example(title: String, host: String) -> Self {
            Self(id: host, title: title, host: host, source: "Tab", symbol: "macwindow", action: .blank)
        }
    }
#endif
