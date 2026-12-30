import Foundation

/// One bounded group of matches, newest first.
nonisolated struct LibraryPage: Equatable, Sendable {
    /// The last entry of a page, where the next one continues.
    ///
    /// It names the entry instead of counting matches, so visits added or deleted meanwhile don’t move the next page.
    struct Cursor: Equatable, Sendable {
        /// The position of the stored group that holds the entry.
        let block: Int
        /// The place of the entry inside its group, for when it was deleted since.
        let index: Int
        /// The entry.
        let id: UUID
    }

    /// The matches.
    var entries: [LibraryEntry] = []
    /// Where older matches continue, or nil when there are none.
    var next: Cursor?
}
