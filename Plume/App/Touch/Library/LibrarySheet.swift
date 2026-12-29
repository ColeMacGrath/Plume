import SwiftUI

/// History, bookmarks and archived tabs of the space on screen.
struct LibrarySheet: View {
    /// The window.
    let stage: Stage
    /// The tabs of the space that this list belongs to.
    @State private var tabs: TabsModel
    @State private var model: LibraryBrowser
    @State private var isFull = false
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    @Environment(\.dismiss) private var dismiss

    /// Reads one collection.
    ///
    /// - Parameters:
    ///   - stage: The window.
    ///   - collection: What to show first.
    ///   - source: The library of the space on screen.
    init(stage: Stage, collection: LibraryCollection, source: LibraryAccess) {
        self.stage = stage
        let sessions = stage.browser.sessions, tabs = stage.browser.tabs
        let site: WebAddress? =
            if case .web(let address, true) = tabs.current?.navigation.location { address } else { nil }
        let browser = LibraryBrowser(
            store: source.store, space: source.space, recorder: sessions.history, current: site, collection: collection,
            lookup: sessions.space.removal)
        browser.visitsDeleted = { [weak sessions] in sessions?.forgetClosedTabs() }
        browser.restoreTab = { [weak tabs] entry in
            guard let tabs, let site = entry.destination, let id = tabs.restoreArchived(site) else { return false }
            Task {
                await tabs.flush()
                // Keep the archive copy if the new tab could not be saved.
                guard tabs.ready, !tabs.hasUnsavedChanges, tabs.session.tabs.contains(where: { $0.id == id }) else {
                    return
                }
                try? await source.store.deleteArchived(entry, space: source.space)
            }
            return true
        }
        _model = State(initialValue: browser)
        _tabs = State(initialValue: tabs)
    }

    var body: some View {
        NavigationStack {
            List {
                if model.incomplete { Text("History deleted. Some website data may remain.") }
                if isFull { Text("Close a tab to open another page.") }
                ForEach(model.items, id: \.id) { entry in
                    LibraryEntryRow(entry: entry, model: model) { open(entry) }
                }
                if model.stalled {
                    Button("Try again") { model.retry() }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                } else if model.more {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .task(id: model.next) { await model.extend() }
                }
            }
            .listStyle(.plain)
            .overlay { message }
            .searchable(text: $model.search, prompt: "Search this space")
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark", role: .close) { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Picker("Library", selection: $model.collection) {
                        Text("History").tag(LibraryCollection.history)
                        Text("Bookmarks").tag(LibraryCollection.bookmarks)
                        Text("Archive").tag(LibraryCollection.archive)
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .primaryAction) { action }
            }
        }
        .task(id: model.revision) { await model.load() }
        .sheet(item: $model.action) { action in
            ScrollView { LibraryEditor(model: model, action: action) }
                .scrollBounceBehavior(.basedOnSize)
                .presentationDetents([.medium, .large])
        }
    }

    private var title: LocalizedStringKey {
        switch model.collection {
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .archive: "Archived tabs"
        }
    }

    @ViewBuilder private var action: some View {
        switch model.collection {
        case .history:
            Menu("Clear history", systemImage: "trash") {
                Button("Last hour") { model.action = .erase(nil, .now.addingTimeInterval(-3600)) }
                Button("Last 24 hours") { model.action = .erase(nil, .now.addingTimeInterval(-86400)) }
                Divider()
                Button("All time", role: .destructive) { model.action = .erase(nil, .distantPast) }
            }
        case .bookmarks:
            Button("Add bookmark", systemImage: "plus") { model.action = .edit(nil) }
        case .archive:
            Menu("Archive sleeping tabs after", systemImage: "clock.badge.checkmark") {
                Picker("Archive sleeping tabs after", selection: $archiveDays) { ArchiveChoices() }
            }
        }
    }

    @ViewBuilder private var message: some View {
        if model.failed {
            SceneMessage("Library unavailable", scene: .unavailable) {
                Button("Try again") { model.restart() }
            }
        } else if model.items.isEmpty, !model.loading {
            if model.search.isEmpty {
                SceneMessage("No entries here", scene: .library)
            } else {
                SceneMessage("No results for “\(model.search)”", scene: .search) {
                    Text("Check the spelling or try another search.")
                }
            }
        }
    }

    private func open(_ entry: LibraryEntry) {
        // An entry opens in its own space only, with that space’s website data and history.
        guard stage.browser.tabs === tabs, let site = entry.destination else { return }
        if model.collection == .archive {
            isFull = model.restoreTab?(entry) != true
            if !isFull { dismiss() }
        } else {
            isFull = tabs.session.tabs.count >= 1000
            guard !isFull else { return }
            dismiss()
            if stage.browser.tab.isBlank { stage.go(to: site) } else { stage.newTab(site, from: stage.lastTap) }
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            if let source = LibraryAccess.ordinary(stage.browser.sessions) {
                LibrarySheet(stage: stage, collection: .history, source: source)
            }
        }
    }
#endif
