#if DEBUG
    import Foundation

    /// In-memory collections for library previews and tests.
    actor FakeLibraryStore: LibraryStore {
        private var values: [UUID: [LibraryCollection: [LibraryEntry]]] = [:]

        /// Creates a disposable library.
        ///
        /// - Parameters:
        ///   - space: The sample profile.
        ///   - samples: Trusted offline visits for the profile.
        ///   - archived: Sample dormant links for the archive sheet.
        ///   - bookmarks: Saved destinations for a populated local search.
        init(
            space: UUID = UUID(), samples: [LibraryEntry] = [], archived: [LibraryEntry] = [],
            bookmarks: [LibraryEntry] = []
        ) {
            values[space] = [.history: samples, .archive: archived, .bookmarks: bookmarks]
        }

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
            page(text, in: collection, space: space, offset: 0, limit: limit)
        }

        func revise(_ old: LibraryEntry, to replacement: LibraryEntry?, space: UUID?) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            guard let index = values[space]?[.bookmarks]?.firstIndex(of: old) else {
                throw LocalStorage.Failure.invalid
            }
            if let replacement {
                try replacement.validate()
                guard old.id == replacement.id else { throw LocalStorage.Failure.invalid }
                values[space]?[.bookmarks]?[index] = replacement
            } else {
                values[space]?[.bookmarks]?.remove(at: index)
            }
        }

        func page(_ text: String, in collection: LibraryCollection, space: UUID?, offset: Int, limit: Int)
            -> [LibraryEntry]
        {
            guard let space, offset >= 0, limit > 0, text.utf8.count <= WebAddress.limit else { return [] }
            let query = text.lowercased()
            return Array(
                (values[space]?[collection] ?? []).reversed().filter {
                    query.isEmpty || $0.searchable.contains(query)
                }.dropFirst(offset).prefix(min(100, limit)))
        }

        func deleteVisit(_ visit: LibraryEntry, space: UUID?) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            guard let i = values[space]?[.history]?.firstIndex(of: visit) else { throw LocalStorage.Failure.invalid }
            values[space]?[.history]?.remove(at: i)
        }

        func deleteArchived(_ entry: LibraryEntry, space: UUID?) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            guard let i = values[space]?[.archive]?.firstIndex(of: entry) else { throw LocalStorage.Failure.invalid }
            values[space]?[.archive]?.remove(at: i)
        }

        func eraseHistory(in space: UUID?, authority: String?, since: Date) throws {
            guard let space else { throw LocalStorage.Failure.privateSession }
            for kind in [LibraryCollection.history, .archive] {
                values[space]?[kind]?.removeAll { entry in
                    entry.date >= since
                        && (authority == nil
                            || URL(string: entry.address).flatMap(WebAddress.init)?.authority == authority)
                }
            }
        }
    }
#endif
