import Foundation
import SwiftData

/// The sandboxed record for one window, excluding page snapshots, interaction state and form data.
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
nonisolated struct SavedTabs: Codable, Equatable {
    private struct Entry: Codable, Equatable {
        let id: UUID
        let address: String?
        let pinned: Bool
        let pinTitle: String?
        let customName: String?
        let artwork: PinArtwork?
        let artworkDetail: Data?
        let packedArtwork: Data?
        let icon: Data?
        let keepAwake: Bool
        let closed: Bool
        let inactiveSince: Date?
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
    /// - Parameters:
    ///   - session: A regular window.
    ///   - includingIcons: True only for local encrypted storage. Exports omit pin titles and images.
    init(_ session: TabSession, includingIcons: Bool = false) {
        selection = session.selection
        var remaining = includingIcons ? 512 * 1024 : 0
        entries = session.tabs.map {
            var artwork = includingIcons && $0.pinned && $0.savedAddress?.url.scheme == "https" ? $0.artwork : nil
            let icon = Self.picture($0.pinIcon, pinned: $0.pinned, address: $0.savedAddress, remaining: &remaining)
            if let image = artwork, image.detail != nil || image.packed != nil, !Self.reserve(&remaining) {
                artwork = image.compact
            }
            return Entry(
                id: $0.id,
                address: $0.savedAddress?.url.scheme?.lowercased() == "http"
                    ? nil : $0.savedAddress?.url.absoluteString,
                pinned: $0.pinned,
                pinTitle: includingIcons && $0.pinned && $0.savedAddress?.url.scheme == "https"
                    ? Tab.cleanPinTitle($0.pinTitle) : nil,
                customName: includingIcons && $0.pinned && $0.savedAddress?.url.scheme == "https"
                    ? Tab.cleanPinTitle($0.customName) : nil,
                artwork: artwork, artworkDetail: artwork?.detail, packedArtwork: artwork?.packed,
                icon: icon,
                keepAwake: $0.keepAwake, closed: $0.state == .closed, inactiveSince: $0.inactiveSince)
        }
    }

    // Reserve a full slot even for tiny streams to bound the number of expanded pictures.
    private static func reserve(_ remaining: inout Int) -> Bool {
        guard remaining >= IsolatedImage.pinBudget else { return false }
        remaining -= IsolatedImage.pinBudget
        return true
    }

    private static func picture(_ data: Data?, pinned: Bool, address: WebAddress?, remaining: inout Int) -> Data? {
        guard pinned, address?.url.scheme == "https", let data, data.count <= min(remaining, 4096),
            data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        else { return nil }
        remaining -= data.count
        return data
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
        var remaining = 512 * 1024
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
            var artwork = entry.pinned && address != nil ? entry.artwork : nil
            let icon = picture(entry.icon, pinned: entry.pinned, address: address, remaining: &remaining)
            if let compact = artwork, entry.artworkDetail != nil || entry.packedArtwork != nil,
                reserve(&remaining)
            {
                artwork = compact.restoring(detail: entry.artworkDetail, packed: entry.packedArtwork) ?? compact
            }
            tabs.append(
                Tab(
                    id: entry.id, address: address, pinned: entry.pinned,
                    pinTitle: entry.pinned && address != nil ? Tab.cleanPinTitle(entry.pinTitle) : nil,
                    customName: entry.pinned && address != nil ? Tab.cleanPinTitle(entry.customName) : nil,
                    artwork: artwork,
                    pinIcon: icon,
                    keepAwake: entry.keepAwake, state: state,
                    inactiveSince: entry.inactiveSince))
        }
        if let selected = saved.selection {
            guard ids.contains(selected) else { throw Failure.invalid }
        } else if tabs.contains(where: { $0.state != .closed }) {
            throw Failure.invalid
        }
        return TabSession(tabs: tabs, selection: saved.selection)
    }
}
