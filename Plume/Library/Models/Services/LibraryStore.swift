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
    private func blocks(_ collection: LibraryCollection, space: UUID, newestOnly: Bool = false) -> FetchDescriptor<
        LibraryBlock
    > {
        let kind = collection.rawValue
        var query = FetchDescriptor<LibraryBlock>(
            predicate: #Predicate { $0.space == space && $0.kind == kind },
            sortBy: [SortDescriptor(\.position, order: .reverse)])
        if newestOnly { query.fetchLimit = 1 }
        return query
    }

    /// Appends ordinary records and commits the whole request together.
    ///
    /// - Parameters:
    ///   - entries: New records in chronological order.
    ///   - collection: History or bookmarks.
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
        for block in try context.fetch(check, batchSize: 64) {
            try Task.checkCancellation()
            if incoming.count == 1, let id = incoming.first {
                guard try !block.contains(id, using: key) else { throw Failure.invalid }
            } else {
                guard try incoming.isDisjoint(with: block.ids(using: key)) else { throw Failure.invalid }
            }
        }
        for entry in entries { try entry.validate() }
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
        guard let space, limit > 0, text.utf8.count <= WebAddress.limit else { return [] }
        let needle = Data(text.lowercased().utf8)
        let key = try cipher()
        let context = try context()
        var result: [LibraryEntry] = []
        var query = blocks(collection, space: space)
        query.includePendingChanges = false
        query.propertiesToFetch = [\.index, \.position, \.space, \.kind]
        for block in try context.fetch(query, batchSize: 64) {
            try Task.checkCancellation()
            guard try block.mayContain(needle, using: key) else { continue }
            for entry in try block.entries(using: key).reversed() {
                if needle.isEmpty || Data(entry.searchable.utf8).range(of: needle) != nil {
                    result.append(entry)
                    if result.count == min(limit, 100) { return result }
                }
            }
        }
        return result
    }

    /// Deletes visits and their pictures without affecting bookmarks or other spaces.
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
        for block in try context.fetch(blocks(.history, space: space)) {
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
                    space: space, collection: .history, position: block.position, entries: remaining)
                try replacement.protect(using: key)
                context.insert(replacement)
            }
        }
        if context.hasChanges { try context.save() }
    }
}
