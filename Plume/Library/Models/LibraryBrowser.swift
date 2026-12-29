import Foundation
import Observation

/// One window’s search, bookmark editor and confirmed history operations.
@Observable final class LibraryBrowser: Identifiable {
    /// A frozen target for a secondary sheet.
    enum Action: Identifiable {
        /// Add a bookmark or edit a copy.
        case edit(LibraryEntry?)
        /// Delete a single bookmark.
        case forget(LibraryEntry)
        /// Delete one authenticated visit.
        case visit(LibraryEntry)
        /// Delete visits by site or by cutoff date.
        case erase(WebAddress?, Date)

        var id: String {
            switch self {
            case .edit: "edit"
            case .forget: "forget"
            case .visit: "visit"
            case .erase: "erase"
            }
        }
    }

    /// The owning window's restore action, unavailable in previews without a window.
    var restoreTab: ((LibraryEntry) -> Bool)?

    /// Tells the owning space that visits were deleted, so nothing else keeps their addresses.
    var visitsDeleted: () -> Void = {}

    /// The selected group in this space.
    var collection: LibraryCollection { didSet { restart() } }
    /// Literal local filter.
    var search = "" { didSet { restart() } }
    /// The current editor or confirmation.
    var action: Action?
    /// Stable snapshot of the current results.
    private(set) var items: [LibraryEntry] = []
    /// Whether these are the newest matches.
    var isFirst: Bool { passed.isEmpty }
    /// Whether there are more results.
    var more: Bool { next != nil }
    /// Where the pages before this one ended, for going back.
    private var passed: [LibraryPage.Cursor] = []
    /// Where older matches continue.
    private(set) var next: LibraryPage.Cursor?
    /// The lookup generation linked to the presenting view’s task.
    private(set) var revision = 0
    /// Whether the current read failed.
    private(set) var failed = false
    /// Whether a search is outstanding.
    private(set) var loading = true
    /// Whether the last website group removal could not be verified.
    private(set) var incomplete = false
    /// The committed HTTPS location when the sheet opened.
    let current: WebAddress?
    /// A scoped lookup provided by the app, only for explicit site deletion.
    let lookup: (WebAddress) async -> WebsiteRemoval?
    private let store: any LibraryStore
    private let space: UUID
    private let recorder: LibraryModel?
    private let count = 40

    /// Creates an isolated browser for one ordinary space.
    ///
    /// - Parameters:
    ///   - store: Scoped storage.
    ///   - space: The ordinary profile identifier.
    ///   - recorder: The queue to drain before reading or erasing history.
    ///   - current: Optional starting address for a new bookmark.
    ///   - collection: The initial collection.
    ///   - lookup: The space’s website record lookup.
    init(
        store: any LibraryStore, space: UUID, recorder: LibraryModel? = nil, current: WebAddress? = nil,
        collection: LibraryCollection = .history, lookup: @escaping (WebAddress) async -> WebsiteRemoval? = { _ in nil }
    ) {
        self.store = store
        self.space = space
        self.recorder = recorder
        self.current = current
        self.collection = collection
        self.lookup = lookup
    }

    /// Returns to the first page after a mutation or filter change.
    func restart() {
        passed = []
        invalidate()
    }

    /// Goes forward or back one bounded group.
    ///
    /// - Parameter forward: Whether to show older matches.
    func turn(forward: Bool) {
        guard !loading else { return }
        if forward {
            guard let next else { return }
            passed.append(next)
        } else {
            guard passed.popLast() != nil else { return }
        }
        invalidate()
    }

    private func invalidate() {
        items = []
        next = nil
        loading = true
        failed = false
        #if os(iOS)
            stalled = false
        #endif
        revision += 1
    }

    /// Reads one page.
    func load() async {
        let generation = revision
        do {
            if !search.isEmpty { try await Task.sleep(for: .milliseconds(140)) }
            if collection == .history { await recorder?.flush() }
            guard !Task.isCancelled, generation == revision else { return }
            let page = try await store.page(search, in: collection, space: space, after: passed.last, limit: count)
            guard !Task.isCancelled, generation == revision else { return }
            items = page.entries
            next = page.next
        } catch {
            guard !Task.isCancelled, generation == revision else { return }
            failed = true
        }
        loading = false
    }

    #if os(iOS)
        /// Whether the next matches could not be read, so the list offers to try again.
        private(set) var stalled = false

        /// Lets the list ask for the next matches again.
        func retry() { stalled = false }

        /// Adds the next matches below the ones on screen, for a list that scrolls on.
        func extend() async {
            guard let start = next, !loading else { return }
            let generation = revision
            do {
                let page = try await store.page(search, in: collection, space: space, after: start, limit: count)
                guard !Task.isCancelled, generation == revision, next == start else { return }
                // A deleted entry can leave the page before it one longer, and a list can’t show an entry twice.
                let shown = Set(items.map(\.id))
                items += page.entries.filter { !shown.contains($0.id) }
                next = page.next
            } catch {
                guard !Task.isCancelled, generation == revision else { return }
                stalled = true
            }
        }
    #endif

    /// Commits the exact confirmed operation and refreshes results.
    ///
    /// - Parameters:
    ///   - request: The displayed operation.
    ///   - value: The edited bookmark for a save.
    ///   - group: A separate optional website removal selected by the user.
    /// - Throws: A storage or validation error, leaving the editor open.
    func apply(_ request: Action, value: LibraryEntry?, group: WebsiteRemoval?) async throws {
        switch request {
        case .edit(let old):
            guard let value else { throw LocalStorage.Failure.invalid }
            if let old {
                try await store.revise(old, to: value, space: space)
            } else {
                try await store.append([value], to: .bookmarks, in: space)
            }
            collection = .bookmarks
            search = ""
        case .forget(let entry):
            try await store.revise(entry, to: nil, space: space)
        case .visit(let entry):
            await recorder?.flush()
            if collection == .archive {
                try await store.deleteArchived(entry, space: space)
            } else {
                try await store.deleteVisit(entry, space: space)
                visitsDeleted()
            }
        case .erase(let site, let date):
            await recorder?.flush()
            try await store.eraseHistory(in: space, authority: site?.authority, since: date)
            visitsDeleted()
            incomplete = false
            if let site, let group, let host = site.url.host()?.lowercased(),
                WebsiteRemoval.matches(host: host, domain: group.domain)
            {
                do { try await group.remove() } catch { incomplete = true }
            }
        }
        action = nil
        restart()
    }
}
