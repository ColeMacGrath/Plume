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

    /// Queues a completed HTTPS document without its query, fragment or any page content.
    ///
    /// - Parameters:
    ///   - address: The engine's checked final location.
    ///   - title: The page title, discarded when oversized or unsafe to display.
    func record(_ address: WebAddress, title: String?) {
        guard address.url.scheme?.lowercased() == "https",
            var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: true)
        else { return }
        parts.query = nil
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

    /// Waits for queued writes to settle before quitting or deleting visits.
    func flush() async {
        while let writer { await writer.value }
    }
}
