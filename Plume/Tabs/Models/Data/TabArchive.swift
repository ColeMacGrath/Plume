import Foundation
import SwiftData

/// The sandboxed record for one window, containing no pictures, page state or form data.
@Model nonisolated final class TabArchive {
    /// The window owning this record.
    var window: UUID
    /// A bounded encoding of the tabs in display order.
    var payload: Data

    /// Creates a record for an ordinary window.
    ///
    /// - Parameters:
    ///   - window: The window identity.
    ///   - payload: The encoded session.
    init(window: UUID, payload: Data) {
        self.window = window
        self.payload = payload
    }
}

/// The only fields that survive quitting.
nonisolated struct SavedTabs: Codable {
    private struct Entry: Codable {
        let id: UUID
        let address: String?
        let pinned: Bool
        let keepAwake: Bool
        let closed: Bool
    }

    /// The record cannot be restored safely.
    enum Failure: Error {
        /// Invalid address, size, identity or selection.
        case invalid
    }

    private let selection: UUID?
    private let entries: [Entry]

    /// Copies ordinary tab metadata without the engine's interaction state.
    ///
    /// - Parameter session: A regular window.
    init(_ session: TabSession) {
        selection = session.selection
        entries = session.tabs.map {
            Entry(
                id: $0.id, address: $0.address?.url.absoluteString, pinned: $0.pinned,
                keepAwake: $0.keepAwake, closed: $0.state == .closed)
        }
    }

    /// Decodes a saved window and defers every background page.
    ///
    /// - Parameter data: The saved metadata.
    /// - Returns: The validated session with at most one live tab.
    /// - Throws: A decoding error or an invalid record error.
    static func restore(_ data: Data) throws -> TabSession {
        guard data.count <= 16 * 1024 * 1024 else { throw Failure.invalid }
        let saved = try JSONDecoder().decode(Self.self, from: data)
        guard saved.entries.count <= 1000 else { throw Failure.invalid }
        var ids = Set<UUID>()
        var tabs: [Tab] = []
        for entry in saved.entries {
            guard ids.insert(entry.id).inserted, !entry.closed || (entry.pinned && entry.id != saved.selection)
            else { throw Failure.invalid }
            var address: WebAddress?
            if let text = entry.address {
                guard text.utf8.count <= WebAddress.limit,
                    let url = URL(string: text, encodingInvalidCharacters: false),
                    url.scheme?.lowercased() == "https", let checked = WebAddress(url)
                else { throw Failure.invalid }
                address = checked
            }
            let state: Tab.State = entry.closed ? .closed : entry.id == saved.selection ? .open : .asleep
            tabs.append(
                Tab(id: entry.id, address: address, pinned: entry.pinned, keepAwake: entry.keepAwake, state: state))
        }
        if let selected = saved.selection {
            guard ids.contains(selected) else { throw Failure.invalid }
        } else if tabs.contains(where: { $0.state != .closed }) {
            throw Failure.invalid
        }
        return TabSession(tabs: tabs, selection: saved.selection)
    }
}
