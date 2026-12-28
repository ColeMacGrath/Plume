import Foundation

/// A space’s library session factory, unavailable without a storage identity.
struct LibraryAccess {
    /// A process-local store for Debug or the ordinary encrypted store.
    let store: any LibraryStore
    /// The identity shared by windows using the same library.
    let space: UUID

    /// Resolves the space once for commands and the library sheet.
    ///
    /// - Parameter sessions: The owning application.
    /// - Returns: Nil when the ordinary profile is unavailable.
    static func ordinary(_ sessions: WindowSessions) -> Self? {
        #if DEBUG
            sessions.previewLibrary
        #else
            guard let store = sessions.store as? any LibraryStore, let space = sessions.space.identifier,
                !sessions.space.removing, !sessions.space.removed
            else { return nil }
            return Self(store: store, space: space)
        #endif
    }

    /// Moves tabs that slept for a long time from a window to the archive of its space.
    ///
    /// - Parameters:
    ///   - tabs: The window’s tabs.
    ///   - days: The chosen number of unused days.
    func archive(from tabs: TabsModel, days: Int) async {
        await tabs.tidy(days: days) { batch in
            let entries = try batch.map { tab in
                guard let address = tab.address else { throw LocalStorage.Failure.invalid }
                let candidate = tabs.decoration(for: tab.id).title ?? address.authority
                let title =
                    candidate.utf8.count <= 1024
                        && candidate.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
                    ? candidate : address.authority
                return LibraryEntry(address: address.url.absoluteString, title: title)
            }
            try await store.append(entries, to: .archive, in: space)
        }
    }

    #if DEBUG
        /// Creates a disposable collection, seeded only in the requested offline preview.
        static func disposable() -> Self {
            let space = UUID()
            if CommandLine.arguments.contains("-preview-command-library") {
                let visit = LibraryEntry(address: "https://cove.example/", title: "Evening at the cove")
                let favorite = LibraryEntry(address: "https://chart.example/", title: "A chart of the bay")
                return Self(
                    store: FakeLibraryStore(space: space, samples: [visit], bookmarks: [favorite]), space: space)
            }
            var entries: [LibraryEntry] = []
            let archive = CommandLine.arguments.contains("-preview-archive")
            if CommandLine.arguments.contains("-preview-library") || archive {
                for (index, title) in [
                    "The winter tide", "A coastal field guide", "Night skies", "Salt marshes", "Migrating birds",
                ].enumerated() {
                    let host = ["tide", "field", "stars", "marsh", "birds"][index]
                    entries.append(
                        LibraryEntry(
                            address: "https://" + host + ".example/", title: title,
                            date: Date.now.addingTimeInterval(Double(index - 6) * 900)))
                }
            }
            return Self(
                store: FakeLibraryStore(
                    space: space, samples: archive ? [] : entries, archived: archive ? entries : []), space: space)
        }
    #endif
}
