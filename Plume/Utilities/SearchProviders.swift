import Foundation
import Observation

/// One reviewed HTTPS query template.
///
/// It never receives a key event or an unsubmitted query.
nonisolated struct SearchProvider: Identifiable, Codable, Equatable, Sendable {
    /// Stable identity independent of editable fields.
    let id: UUID
    /// Short label used alongside the real host.
    var name: String
    /// Unique lowercase keyword without the colon.
    var shortcut: String
    /// HTTPS address with a single search placeholder.
    var template: String

    /// The validated destination shown before saving or using a shortcut.
    var host: String? {
        guard (1...48).contains(name.utf8.count), !name.trimmingCharacters(in: .whitespaces).isEmpty,
            name.unicodeScalars.allSatisfy({
                ![.control, .format, .lineSeparator, .paragraphSeparator].contains(
                    $0.properties.generalCategory)
            }),
            (1...16).contains(shortcut.utf8.count),
            shortcut.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) }),
            template.utf8.count <= 2048, template.hasPrefix("https://"),
            template.components(separatedBy: "%s").count == 2,
            let path = template.dropFirst(8).firstIndex(of: "/"),
            template[path...].contains("%s"), !template.contains("\\"),
            let sample = URL(
                string: template.replacingOccurrences(of: "%s", with: "term"),
                encodingInvalidCharacters: false),
            sample.user == nil, sample.password == nil, sample.fragment == nil,
            let site = WebAddress(sample)
        else { return nil }
        return site.authority
    }

    /// Builds the submitted URL without interpreting the phrase as a URL component.
    ///
    /// - Parameter phrase: Text confirmed by the user.
    /// - Returns: A validated address on the displayed host, or nil for invalid input.
    func search(_ phrase: String) -> WebAddress? {
        guard !phrase.isEmpty, phrase.utf8.count <= WebAddress.limit, let host,
            let encoded = phrase.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
            let result = URL(
                string: template.replacingOccurrences(of: "%s", with: encoded),
                encodingInvalidCharacters: false),
            let address = WebAddress(result), address.authority == host
        else { return nil }
        return address
    }
}

/// Search choices shared by the Command Bar, address field and Start Page.
@Observable final class SearchProviders {
    /// One preference store for all windows.
    ///
    /// Debug keeps changes in memory.
    static let shared: SearchProviders = {
        #if DEBUG
            SearchProviders(defaults: nil)
        #else
            SearchProviders(defaults: .standard)
        #endif
    }()
    private static let key = "search.providers.v1"
    private static let builtIns = [
        SearchProvider(id: UUID(), name: "Google", shortcut: "g", template: "https://www.google.com/search?q=%s"),
        SearchProvider(id: UUID(), name: "DuckDuckGo", shortcut: "d", template: "https://duckduckgo.com/?q=%s"),
        SearchProvider(
            id: UUID(), name: "Brave Search", shortcut: "b", template: "https://search.brave.com/search?q=%s"),
    ]

    private struct Saved: Codable {
        var choice = "g"
        var custom: [SearchProvider] = []
    }

    private var saved = Saved() {
        didSet { ProtectedPreference.write(saved, key: Self.key, in: defaults) }
    }
    private let defaults: UserDefaults?
    /// Whether the saved choice can’t be read.
    ///
    /// Plume never picks a search engine in its place, so nothing is searched until someone chooses again.
    private(set) var needsChoice = false
    /// Counts searches that had no engine, so a window can ask.
    private(set) var refusals = 0

    /// Opens the saved choice.
    ///
    /// - Parameter defaults: The preferences with the choice, or nil to keep it in memory.
    init(defaults: UserDefaults?) {
        self.defaults = defaults
        load()
    }

    private func load() {
        switch ProtectedPreference.stored(Self.key, in: defaults) as ProtectedPreference.Stored<Saved> {
        case .absent: needsChoice = false
        case .unreadable: needsChoice = true
        case .value(let item):
            let entries = Self.builtIns + item.custom
            guard item.custom.count <= 32, item.custom.allSatisfy({ $0.host != nil }),
                Set(entries.map(\.shortcut)).count == entries.count,
                Set(entries.map(\.id)).count == entries.count, entries.contains(where: { $0.shortcut == item.choice })
            else {
                needsChoice = true
                return
            }
            saved = item
            needsChoice = false
        }
    }

    /// Resolves a line that someone submitted, and asks for a search engine when it needs one.
    ///
    /// The search itself is never sent later by surprise. The person submits it again.
    ///
    /// - Parameter input: A complete line in a search or address control.
    /// - Returns: The checked address, or nil when there is nothing to open.
    func submitted(_ input: String) -> WebAddress? {
        // The installation key can arrive after the first read.
        if needsChoice { load() }
        if let address = resolve(input)?.address { return address }
        if lacksEngine(for: input) { refusals += 1 }
        return nil
    }

    /// Whether a line is a search that has no engine to go to.
    ///
    /// - Parameter input: The current draft.
    /// - Returns: False for addresses, for shortcuts and when an engine is chosen.
    func lacksEngine(for input: String) -> Bool {
        guard needsChoice, input.utf8.count <= WebAddress.limit,
            !input.trimmingCharacters(in: .whitespaces).hasPrefix(":")
        else { return false }
        var searched = false
        _ = AddressInput.destination(input) { _ in
            searched = true
            return nil
        }
        return searched
    }

    /// The original three engines followed by local additions.
    var all: [SearchProvider] { Self.builtIns + saved.custom }
    /// Engines the user may edit or remove.
    var custom: [SearchProvider] { saved.custom }
    /// The default provider's shortcut, used as the stable preference across launches.
    ///
    /// Empty while the saved choice can’t be read.
    var choice: String {
        get { needsChoice ? "" : saved.choice }
        set {
            guard all.contains(where: { $0.shortcut == newValue }) else { return }
            needsChoice = false
            saved.choice = newValue
        }
    }

    /// Checks a new entry or edit, including shortcut conflicts.
    ///
    /// - Parameter item: An uncommitted Settings draft.
    /// - Returns: Whether the draft may replace its original entry.
    func valid(_ item: SearchProvider) -> Bool {
        item.host != nil && !all.contains { $0.shortcut == item.shortcut && $0.id != item.id }
            && !Self.builtIns.contains { $0.id == item.id }
            && (custom.count < 32 || custom.contains { $0.id == item.id })
    }

    /// Saves an explicit custom provider choice without contacting it.
    ///
    /// - Parameter item: The confirmed draft.
    func save(_ item: SearchProvider) {
        guard valid(item) else { return }
        var next = saved
        if let index = next.custom.firstIndex(where: { $0.id == item.id }) {
            if next.choice == next.custom[index].shortcut { next.choice = item.shortcut }
            next.custom[index] = item
        } else {
            next.custom.append(item)
        }
        saved = next
    }

    /// Removes one custom engine after another default has been selected.
    ///
    /// - Parameter item: The selected custom engine.
    func remove(_ item: SearchProvider) {
        guard choice != item.shortcut else { return }
        saved.custom.removeAll { $0.id == item.id }
    }

    /// Resolves the active provider for an input, including a one-search shortcut.
    ///
    /// - Parameter input: The current draft.
    /// - Returns: Nil for an unknown shortcut, with no fallback to a different engine.
    func provider(for input: String) -> SearchProvider? {
        let text = input.prefix(WebAddress.limit).drop(while: \.isWhitespace)
        let code =
            text.first == ":" ? String(text.dropFirst().prefix(while: { !$0.isWhitespace })).lowercased() : choice
        return all.first { $0.shortcut == code }
    }

    /// Parses typed addresses and routes only actual searches to the selected provider.
    ///
    /// - Parameter input: A complete line in a search or address control.
    /// - Returns: The checked address and whether it represents a search.
    func resolve(_ input: String) -> (address: WebAddress, search: Bool)? {
        guard input.utf8.count <= WebAddress.limit, input.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let provider = provider(for: input)
        let text = input.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix(":") {
            guard let provider, let split = text.firstIndex(where: \.isWhitespace),
                let result = provider.search(String(text[split...]).trimmingCharacters(in: .whitespaces))
            else { return nil }
            return (result, true)
        }
        var searched = false
        guard
            let address = AddressInput.destination(
                text,
                search: { phrase in
                    searched = true
                    return provider?.search(phrase)
                })
        else { return nil }
        return (address, searched)
    }
}
