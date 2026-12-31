import Foundation
import Observation

/// Serializes completed visits for one ordinary space across its windows.
@Observable final class LibraryModel {
    /// Whether a visit could not be saved during this session.
    private(set) var missedVisit = false
    /// Whether a visit arrived while another window was being saved.
    var hasPendingWrite: Bool { writer != nil }
    private let append: ([LibraryEntry]) async throws -> Void
    @ObservationIgnored private var pending: [LibraryEntry] = []
    @ObservationIgnored private var writer: Task<Void, Never>?

    /// Creates an ordinary recorder, returning nil when the space is private.
    ///
    /// - Parameters:
    ///   - space: The space identity, absent for private sessions.
    ///   - store: The receiving library.
    init?(space: UUID?, store: any LibraryStore) {
        guard let space else { return nil }
        append = { entries in try await store.append(entries, to: .history, in: space) }
    }

    #if DEBUG
        /// Creates an offline recorder with a controlled save.
        ///
        /// - Parameter append: Accepts the next batch in arrival order.
        init(testing append: @escaping ([LibraryEntry]) async throws -> Void) {
            self.append = append
        }
    #endif

    /// Queues a completed HTTPS visit, keeping only built-in search terms from its query and no fragment.
    ///
    /// - Parameters:
    ///   - address: The engine's checked final location.
    ///   - title: The page title, discarded when oversized or unsafe to display.
    func record(_ address: WebAddress, title: String?) {
        guard address.url.scheme?.lowercased() == "https",
            var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: true)
        else { return }
        parts.percentEncodedQueryItems = searchTerms(in: parts, authority: address.authority)
        parts.fragment = nil
        guard let url = parts.url, let safe = WebAddress(url), safe.authority == address.authority else { return }
        let name = title ?? ""
        let usable =
            !name.isEmpty && name.utf8.count <= 1024
            && name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            && !name.unicodeScalars.contains(where: { $0.properties.isBidiControl })
        guard pending.count < LibraryBlock.capacity else {
            missedVisit = true
            return
        }
        pending.append(LibraryEntry(address: url.absoluteString, title: usable ? name : safe.authority))
        guard writer == nil else { return }
        writer = Task { [weak self] in
            guard let self else { return }
            while !pending.isEmpty {
                let batch = pending
                pending.removeAll()
                do {
                    try await append(batch)
                } catch {
                    missedVisit = true
                }
            }
            writer = nil
        }
    }

    private func searchTerms(in parts: URLComponents, authority: String) -> [URLQueryItem]? {
        guard parts.percentEncodedQuery != nil else { return nil }
        switch (authority, parts.percentEncodedPath) {
        case ("www.google.com", "/search"), ("duckduckgo.com", "/"), ("search.brave.com", "/search"):
            break
        default:
            return nil
        }

        // Keep the original encoding so a literal plus (%2B) stays distinct from a space (+).
        let terms = parts.percentEncodedQueryItems?.filter { $0.name.removingPercentEncoding == "q" }
        guard let terms, terms.count == 1, let term = terms.first, term.name == "q",
            let value = term.value, !value.isEmpty, !value.contains(";"), value.removingPercentEncoding != nil
        else { return nil }
        return terms
    }

    /// Waits for queued writes to settle before quitting or deleting visits.
    func flush() async {
        while let writer { await writer.value }
    }
}
