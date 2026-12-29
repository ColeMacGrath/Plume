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
            var added: [LibraryEntry] = []
            for entry in entries {
                try entry.validate()
                if ids.insert(entry.id).inserted {
                    added.append(entry)
                } else if collection != .archive {
                    throw LocalStorage.Failure.invalid
                }
            }
            values[space, default: [:]][collection, default: []].append(contentsOf: added)
        }

        func search(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int) -> [LibraryEntry] {
            page(text, in: collection, space: space, after: nil, limit: limit).entries
        }

        func suggestions(_ text: String, in collection: LibraryCollection, space: UUID?, limit: Int)
            -> [LibraryEntry]
        {
            guard let space, limit > 0 else { return [] }
            return Array(
                (values[space]?[collection] ?? []).reversed().filter { $0.isVisible(for: text) }.prefix(limit))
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

        func page(
            _ text: String, in collection: LibraryCollection, space: UUID?, after cursor: LibraryPage.Cursor?,
            limit: Int
        ) -> LibraryPage {
            guard let space, limit > 0, text.utf8.count <= WebAddress.limit else { return LibraryPage() }
            let query = text.lowercased(), all = values[space]?[collection] ?? []
            let end = cursor.map { cursor in
                all.firstIndex { $0.id == cursor.id } ?? min(cursor.index, all.count)
            }
            let matches = all.indices.prefix(end ?? all.count).reversed().filter {
                query.isEmpty || all[$0].searchable.contains(query)
            }
            let shown = matches.prefix(min(100, limit))
            return LibraryPage(
                entries: shown.map { all[$0] },
                next: shown.count < matches.count
                    ? shown.last.map { LibraryPage.Cursor(block: 1, index: $0, id: all[$0].id) } : nil)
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
