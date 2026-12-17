#if DEBUG
    import Foundation

    /// In-memory collections for library previews and tests.
    actor FakeLibraryStore: LibraryStore {
        private var values: [UUID: [LibraryCollection: [LibraryEntry]]] = [:]

        func append(_ entries: [LibraryEntry], to collection: LibraryCollection, in space: UUID?) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            var ids = Set(values[space]?[collection]?.map(\.id) ?? [])
            for entry in entries {
                try entry.validate()
                guard ids.insert(entry.id).inserted else { throw LocalStorage.Failure.invalid }
            }
            values[space, default: [:]][collection, default: []].append(contentsOf: entries)
        }

        func search(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int) -> [LibraryEntry] {
            guard let space, limit > 0, text.utf8.count <= WebAddress.limit else { return [] }
            let query = text.lowercased()
            return Array(
                (values[space]?[collection] ?? []).reversed().filter {
                    query.isEmpty || $0.searchable.contains(query)
                }.prefix(min(100, limit)))
        }

        func eraseHistory(in space: UUID?, authority: String?, since: Date) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            values[space]?[.history]?.removeAll { entry in
                entry.date >= since
                    && (authority == nil || URL(string: entry.address).flatMap(WebAddress.init)?.authority == authority)
            }
        }
    }
#endif
