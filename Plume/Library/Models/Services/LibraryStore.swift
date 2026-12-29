import Foundation
import SwiftData

/// Access to visits and bookmarks scoped to ordinary spaces.
protocol LibraryStore: Actor {
    /// Adds entries in recording order.
    ///
    /// - Parameters:
    ///   - entries: New values.
    ///   - collection: The receiving collection.
    ///   - space: The ordinary owner, absent in private browsing.
    /// - Throws: A validation or storage error.
    func append(_ entries: [LibraryEntry], to collection: LibraryCollection, in space: UUID?) throws

    /// Searches one collection by title or address.
    ///
    /// - Parameters:
    ///   - text: A literal substring.
    ///   - collection: The source collection.
    ///   - space: The owner, absent in private browsing.
    ///   - limit: The maximum number of hits.
    /// - Returns: Matches in reverse recording order.
    /// - Throws: A storage or cancellation error.
    func search(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int) throws -> [LibraryEntry]

    /// Finds what the command bar can show for a phrase.
    ///
    /// The limit counts only matches that a person can see, so hidden parts of newer addresses never push one out.
    ///
    /// - Parameters:
    ///   - text: The typed words.
    ///   - collection: Visits or bookmarks.
    ///   - space: The ordinary owner.
    ///   - limit: The maximum number of hits. As many hits as this mean that there can be more.
    /// - Returns: Matches in the title, folder, site or path, in reverse recording order.
    /// - Throws: A storage or cancellation error.
    func suggestions(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int) throws
        -> [LibraryEntry]

    /// Fetches one bounded search page without returning earlier results.
    ///
    /// - Parameters:
    ///   - text: A literal search.
    ///   - collection: Visits or bookmarks.
    ///   - space: The ordinary owner.
    ///   - cursor: Where the previous page ended, or nil for the newest matches.
    ///   - limit: The maximum number of results.
    /// - Returns: Up to 100 matches in reverse order, and where to continue.
    /// - Throws: A storage or cancellation error.
    func page(
        _ text: String, in collection: LibraryCollection, space: UUID?, after cursor: LibraryPage.Cursor?, limit: Int
    ) throws -> LibraryPage

    /// Replaces or deletes a bookmark only if it is still unchanged.
    ///
    /// - Parameters:
    ///   - old: The exact saved value.
    ///   - replacement: The edited value, or nil to remove it.
    ///   - space: Its ordinary owner.
    /// - Throws: A stale, private, invalid or failed write.
    func revise(_ old: LibraryEntry, to replacement: LibraryEntry?, space: UUID?) throws

    /// Removes exactly one authenticated visit.
    ///
    /// - Parameters:
    ///   - visit: The unchanged record selected for deletion.
    ///   - space: Its ordinary owner.
    /// - Throws: An error on mismatch or failed storage.
    func deleteVisit(_ visit: LibraryEntry, space: UUID?) throws

    /// Removes a specific archived destination after restoration or explicit deletion.
    ///
    /// - Parameters:
    ///   - entry: The complete saved record.
    ///   - space: Its owning profile.
    /// - Throws: A storage error if unavailable, private or already changed.
    func deleteArchived(_ entry: LibraryEntry, space: UUID?) throws

    /// Deletes selected visits and pictures.
    ///
    /// - Parameters:
    ///   - space: The ordinary owner.
    ///   - authority: An exact site or nil for all sites.
    ///   - since: The earliest date to remove.
    /// - Throws: A privacy or storage error.
    func eraseHistory(in space: UUID?, authority: String?, since: Date) throws
}

extension LocalStorage: LibraryStore {
    private func blocks(
        _ collection: LibraryCollection, space: UUID, upTo newest: Int? = nil, newestOnly: Bool = false
    ) -> FetchDescriptor<LibraryBlock> {
        let kind = collection.rawValue, newest = newest ?? .max
        var query = FetchDescriptor<LibraryBlock>(
            predicate: #Predicate { $0.space == space && $0.kind == kind && $0.position <= newest },
            sortBy: [SortDescriptor(\.position, order: .reverse)])
        if newestOnly { query.fetchLimit = 1 }
        return query
    }

    /// Appends ordinary records and commits the whole request together.
    ///
    /// - Parameters:
    ///   - entries: New records in chronological order.
    ///   - collection: History, archived tabs or bookmarks.
    ///   - space: The ordinary space identity, absent for private browsing.
    /// - Throws: A privacy, validation or database error.
    func append(_ entries: [LibraryEntry], to collection: LibraryCollection, in space: UUID?) throws {
        guard let space else { throw Failure.privateSession }
        guard !entries.isEmpty else { return }
        let key = try cipher()
        let context = try context()
        try verifyOwner(space, context)
        let incoming = Set(entries.map(\.id))
        guard incoming.count == entries.count else { throw Failure.invalid }
        var check = blocks(collection, space: space)
        check.propertiesToFetch = [\.identities, \.space, \.kind, \.position]
        check.includePendingChanges = false
        // Every visit gets a new identifier here, so only a repeated write could bring one twice, and that one stands
        // among the newest. Looking through a long history for each page took longer with every visit.
        if collection == .history { check.fetchLimit = 2 }
        var known = Set<UUID>()
        for block in try context.fetch(check, batchSize: 64) {
            try Task.checkCancellation()
            if collection == .archive {
                try known.formUnion(incoming.intersection(block.ids(using: key)))
            } else if incoming.count == 1, let id = incoming.first {
                guard try !block.contains(id, using: key) else { throw Failure.invalid }
            } else {
                guard try incoming.isDisjoint(with: block.ids(using: key)) else { throw Failure.invalid }
            }
        }
        for entry in entries { try entry.validate() }
        let entries = known.isEmpty ? entries : entries.filter { !known.contains($0.id) }
        guard !entries.isEmpty else { return }
        let last = try context.fetch(blocks(collection, space: space, newestOnly: true)).first
        var position = last?.position ?? 0
        var values = try last?.entries(using: key) ?? []
        if values.count == LibraryBlock.textCapacity {
            values = []
        } else if let last {
            position -= 1
            context.delete(last)
        }
        values.append(contentsOf: entries)
        try insert(values, into: collection, space: space, after: position, context: context)
        try context.save()
        if collection == .bookmarks { syncChanged?() }
    }

    /// Packs validated records into a pending write without committing.
    ///
    /// - Parameters:
    ///   - values: The validated records.
    ///   - collection: Their collection.
    ///   - space: The owner.
    ///   - position: The last position already occupied.
    ///   - context: The actor's private write context.
    /// - Throws: An encoding or cancellation error.
    func insert(
        _ values: [LibraryEntry], into collection: LibraryCollection, space: UUID, after position: Int,
        context: ModelContext
    ) throws {
        var next = position
        var rest = values[...]
        while !rest.isEmpty {
            try Task.checkCancellation()
            guard next < Int.max else { throw Failure.invalid }
            next += 1
            let count = LibraryBlock.packingCount(rest)
            let slice = Array(rest.prefix(count))
            rest = rest.dropFirst(count)
            let block = try LibraryBlock(space: space, collection: collection, position: next, entries: slice)
            try block.protect(using: cipher())
            context.insert(block)
        }
    }

    /// Searches folded titles and addresses, newest first.
    ///
    /// - Parameters:
    ///   - text: A literal substring, or empty for the latest entries.
    ///   - collection: The collection to search.
    ///   - space: The ordinary space, absent in private browsing.
    ///   - limit: The requested count, capped at 100.
    /// - Returns: Matching entries from this space only.
    /// - Throws: A storage, decoding or cancellation error.
    func search(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int = 20) throws
        -> [LibraryEntry]
    {
        try matches(text, in: collection, space: space, limit: limit) { _ in true }.entries
    }

    func page(
        _ text: String, in collection: LibraryCollection, space: UUID?, after cursor: LibraryPage.Cursor?, limit: Int
    ) throws -> LibraryPage {
        try matches(text, in: collection, space: space, after: cursor, limit: limit, looksAhead: true) { _ in true }
    }

    func suggestions(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int) throws
        -> [LibraryEntry]
    {
        try matches(text, in: collection, space: space, limit: limit) { $0.isVisible(for: text) }.entries
    }

    /// Reads matches from the newest group back, or from where the previous page ended.
    ///
    /// Only a page looks for one match more than it returns, which tells whether another page follows.
    private func matches(
        _ text: String, in collection: LibraryCollection, space: UUID?, after cursor: LibraryPage.Cursor? = nil,
        limit: Int, looksAhead: Bool = false, where counts: (LibraryEntry) -> Bool
    ) throws -> LibraryPage {
        guard let space, limit > 0, text.utf8.count <= WebAddress.limit else { return LibraryPage() }
        let needle = Data(text.lowercased().utf8)
        let key = try cipher()
        let context = try context()
        let limit = min(limit, 100)
        var result = LibraryPage()
        var last: LibraryPage.Cursor?
        let start = try cursor.map { try resume($0, in: collection, space: space, using: key, context: context) }
        var query = blocks(collection, space: space, upTo: start?.block)
        query.includePendingChanges = false
        query.propertiesToFetch = [\.index, \.position, \.space, \.kind]
        for block in try context.fetch(query, batchSize: 64) {
            try Task.checkCancellation()
            guard try block.mayContain(needle, using: key) else { continue }
            let entries = try block.entries(using: key)
            let end = block.position == start?.block ? min(start?.index ?? 0, entries.count) : entries.count
            for index in entries[..<end].indices.reversed() {
                let entry = entries[index]
                guard needle.isEmpty || Data(entry.searchable.utf8).range(of: needle) != nil, counts(entry) else {
                    continue
                }
                if result.entries.count == limit {
                    result.next = last
                    return result
                }
                result.entries.append(entry)
                last = LibraryPage.Cursor(block: block.position, index: index, id: entry.id)
                if result.entries.count == limit, !looksAhead { return result }
            }
        }
        return result
    }

    /// Finds the last entry of the previous page again.
    ///
    /// A visit that arrives with a picture can split its group, which moves the entry one position up. A deleted entry
    /// leaves only its old place.
    private func resume(
        _ cursor: LibraryPage.Cursor, in collection: LibraryCollection, space: UUID, using key: StorageCipher,
        context: ModelContext
    ) throws -> LibraryPage.Cursor {
        let kind = collection.rawValue, first = cursor.block
        guard first < Int.max else { throw Failure.invalid }
        let second = first + 1
        let query = FetchDescriptor<LibraryBlock>(
            predicate: #Predicate {
                $0.space == space && $0.kind == kind && ($0.position == first || $0.position == second)
            })
        for block in try context.fetch(query) {
            if let index = try block.ids(using: key).firstIndex(of: cursor.id) {
                return LibraryPage.Cursor(block: block.position, index: index, id: cursor.id)
            }
        }
        return cursor
    }

    func revise(_ old: LibraryEntry, to replacement: LibraryEntry?, space: UUID?) throws {
        try replace(old, in: .bookmarks, with: replacement, space: space)
    }

    func deleteVisit(_ visit: LibraryEntry, space: UUID?) throws {
        try replace(visit, in: .history, with: nil, space: space)
    }

    func deleteArchived(_ entry: LibraryEntry, space: UUID?) throws {
        try replace(entry, in: .archive, with: nil, space: space)
    }

    private func replace(
        _ old: LibraryEntry, in collection: LibraryCollection, with replacement: LibraryEntry?, space: UUID?
    ) throws {
        guard let space else { throw Failure.privateSession }
        if let replacement {
            try replacement.validate()
            guard replacement.id == old.id else { throw Failure.invalid }
        }
        let key = try cipher()
        let context = try context()
        try verifyOwner(space, context)
        var query = blocks(collection, space: space)
        query.propertiesToFetch = [\.identities, \.space, \.kind, \.position]
        query.includePendingChanges = false
        var newest = 0
        for block in try context.fetch(query, batchSize: 64) {
            try Task.checkCancellation()
            newest = max(block.position, newest)
            guard try block.contains(old.id, using: key) else { continue }
            var records = try block.entries(using: key)
            guard let index = records.firstIndex(of: old) else { throw Failure.invalid }
            let position = block.position
            records.remove(at: index)
            context.delete(block)
            if let replacement {
                records.insert(replacement, at: index)
                if LibraryBlock.packingCount(records[...]) != records.count {
                    records.remove(at: index)
                    try insert([replacement], into: .bookmarks, space: space, after: newest, context: context)
                }
            }
            if !records.isEmpty {
                try insert(records, into: collection, space: space, after: position - 1, context: context)
            }
            try context.save()
            if collection == .bookmarks { syncChanged?() }
            return
        }
        throw Failure.invalid
    }

    /// Deletes visits, their pictures and archived tabs without affecting bookmarks or other spaces.
    ///
    /// - Parameters:
    ///   - space: The ordinary space to change.
    ///   - authority: An exact host and optional port, or nil for all sites.
    ///   - since: The start of the period to erase.
    /// - Throws: A storage or decoding error. No partial deletion is committed.
    func eraseHistory(in space: UUID?, authority: String? = nil, since: Date = .distantPast) throws {
        guard let space else { throw Failure.privateSession }
        let key = try cipher()
        let context = try context()
        for kind in [LibraryCollection.history, .archive] {
            for block in try context.fetch(blocks(kind, space: space)) {
                try Task.checkCancellation()
                if authority == nil && since == .distantPast {
                    context.delete(block)
                    continue
                }
                let entries = try block.entries(using: key)
                let remaining = entries.filter { entry in
                    guard entry.date >= since else { return true }
                    guard let authority else { return false }
                    return URL(string: entry.address).flatMap(WebAddress.init)?.authority != authority
                }
                guard entries.count != remaining.count else { continue }
                context.delete(block)
                if !remaining.isEmpty {
                    let replacement = try LibraryBlock(
                        space: space, collection: kind, position: block.position, entries: remaining)
                    try replacement.protect(using: key)
                    context.insert(replacement)
                }
            }
        }
        if context.hasChanges { try context.save() }
    }
}
