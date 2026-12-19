import Foundation
import SwiftData

extension LocalStorage {
    private static var syncKey: String { "sync.baseline.v1" }

    /// Reads a sealed local checkpoint.
    ///
    /// Corrupt data never starts a fresh enrollment.
    func checkpoint() throws -> SyncCheckpoint? {
        guard let stored = UserDefaults.standard.object(forKey: Self.syncKey) else { return nil }
        guard let data = stored as? Data else { throw SyncIssue.invalid }
        let plain = try cipher().open(data, for: Self.syncKey, limit: SyncCollection.limit)
        let state = try JSONDecoder().decode(SyncCheckpoint.self, from: plain)
        guard state.revision > 0, !state.account.isEmpty else { throw SyncIssue.invalid }
        try state.collection.validate()
        return state
    }

    /// Saves the acknowledged baseline under this Mac's existing random storage key.
    func acknowledge(_ state: SyncCheckpoint) throws {
        let data = try JSONEncoder().encode(state)
        guard data.count <= SyncCollection.limit else { throw SyncIssue.full }
        let bytes = try cipher().seal(data, for: Self.syncKey)
        try Task.checkCancellation()
        UserDefaults.standard.set(bytes, forKey: Self.syncKey)
    }

    private func bookmarkQuery(_ id: UUID) -> FetchDescriptor<LibraryBlock> {
        let kind = LibraryCollection.bookmarks.rawValue
        return FetchDescriptor<LibraryBlock>(
            predicate: #Predicate { $0.space == id && $0.kind == kind },
            sortBy: [SortDescriptor(\.position)])
    }

    /// Reads only ordinary profile metadata and bookmarks, never history, archive or grants.
    func sharedItems(initial: UUID) throws -> [SyncCollection.Profile] {
        guard initial == initialOwner, initial != SyncCollection.primary else { throw SyncIssue.invalid }
        let key = try cipher()
        let context = try context()
        var budget = SyncCollection.limit
        var items: [SyncCollection.Profile] = []
        for details in try spaces() {
            guard details.id != SyncCollection.primary else { throw SyncIssue.invalid }
            var profile = SyncCollection.Profile(
                id: details.id == initial ? SyncCollection.primary : details.id,
                name: details.name, tint: details.tint)
            var query = bookmarkQuery(details.id)
            query.includePendingChanges = false
            for block in try context.fetch(query, batchSize: 4) {
                try Task.checkCancellation()
                for var item in try block.entries(using: key) {
                    item.picture = nil
                    budget -= 64 + item.title.utf8.count + item.address.utf8.count + (item.folder?.utf8.count ?? 0)
                    guard budget >= 0 else { throw SyncIssue.full }
                    profile.bookmarks.append(item)
                }
            }
            items.append(profile)
        }
        return items
    }

    /// Installs a checked merge in one SwiftData transaction, keeping local restrictions and images.
    ///
    /// - Parameters:
    ///   - initial: The local identity of the first ordinary profile.
    ///   - previous: Source metadata used for the cloud comparison.
    ///   - next: Validated received items.
    /// - Throws: A concurrent local edit, attempted destructive retirement or persistence error.
    func installShared(initial: UUID, previous: [SyncCollection.Profile], next: [SyncCollection.Profile]) throws {
        let old = try sharedItems(initial: initial)
        guard old == previous else { throw SyncIssue.busy }
        try SyncCollection(profiles: next).validate()
        let owners = Set(next.map(\.id))
        guard !owners.contains(initial), Set(old.map(\.id)).isSubset(of: owners) else { throw SyncIssue.invalid }
        let key = try cipher()
        let context = try context()
        let prior = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
        let rows = try context.fetch(FetchDescriptor<SpaceArchive>())
        for (index, profile) in next.enumerated() {
            var details = profile.local(initial, position: index)
            let id = details.id
            if let row = rows.first(where: { $0.id == id }) {
                let original = try row.read(key: key)
                details.blockedScripts = original.blockedScripts
                details.httpSites = original.httpSites
                details.autoplaySites = original.autoplaySites
                if details != original { row.payload = try SpaceArchive(details, key: key).payload }
            } else {
                context.insert(try SpaceArchive(details, key: key))
            }
            if prior[profile.id]?.bookmarks == profile.bookmarks { continue }
            var images: [UUID: LibraryEntry] = [:]
            for block in try context.fetch(bookmarkQuery(id)) {
                for entry in try block.entries(using: key) where entry.picture != nil { images[entry.id] = entry }
                context.delete(block)
            }
            var entries = profile.bookmarks
            for i in entries.indices {
                if let old = images[entries[i].id], old.address == entries[i].address {
                    entries[i].picture = old.picture
                }
            }
            try insert(entries, into: .bookmarks, space: id, after: 0, context: context)
        }
        try Task.checkCancellation()
        if context.hasChanges { try context.save() }
    }
}
