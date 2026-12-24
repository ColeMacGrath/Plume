import SwiftUI

/// A space’s searchable history and bookmarks, presented by the active window.
struct LibraryView: View {
    /// The isolated query and edit session.
    @Bindable var model: LibraryBrowser
    /// Opens one validated result in a new tab.
    let open: (WebAddress) -> Bool
    /// Dismisses the library.
    let close: () -> Void
    @Environment(\.plumeTheme) private var theme
    @FocusState private var focused: Bool
    @State private var full = false
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0

    var body: some View {
        VStack(spacing: Theme.space) {
            HStack {
                Picker("Library", selection: $model.collection) {
                    Text("History").tag(LibraryCollection.history)
                    Text("Bookmarks").tag(LibraryCollection.bookmarks)
                    Text("Archived tabs").tag(LibraryCollection.archive)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if model.collection != .archive {
                    Button("Add bookmark", systemImage: "bookmark.badge.plus") { model.action = .edit(nil) }
                }
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.glass)
            HStack {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                SearchField(
                    draft: $model.search, send: {}, down: { false }, cancel: close,
                    identifier: "librarySearch", prompt: String(localized: "Search this space")
                )
                .focused($focused)
            }
            .font(Theme.title)
            .padding(Theme.space)
            .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.indent))
            if model.incomplete { Text("History deleted. Some website data may remain.") }
            if full { Text("Close a tab to open another page.") }
            ZStack {
                if model.failed {
                    ContentUnavailableView {
                        Label("Library unavailable", systemImage: "exclamationmark.triangle")
                            .lineLimit(nil)
                    } actions: {
                        Button("Try again") { model.restart() }
                    }
                } else if model.loading {
                    Text("Searching…")
                } else if model.items.isEmpty {
                    ContentUnavailableView("No entries here", systemImage: "books.vertical")
                        .lineLimit(nil)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.items, id: \.id) { entry in
                                LibraryRow(entry: entry, model: model) { site in
                                    if model.collection == .archive {
                                        full = model.restoreTab?(entry) != true
                                    } else {
                                        full = !open(site)
                                    }
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Library")
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Library")
                    .id(model.revision)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                if model.collection == .archive {
                    let choices = Picker("Archive sleeping tabs after", selection: $archiveDays) {
                        Text("Never").tag(0)
                        ForEach([7, 14, 30, 90], id: \.self) { days in Text("\(days) days").tag(days) }
                    }
                    choices.accessibilityRepresentation { choices.pickerStyle(.radioGroup) }
                        .fixedSize()
                        .help("Applies to all ordinary spaces. Open a row to restore the tab.")
                } else if model.collection == .history {
                    Menu("Clear history", systemImage: "trash") {
                        Button("Last hour") { model.action = .erase(nil, Date.now.addingTimeInterval(-3600)) }
                        Button("Last 24 hours") { model.action = .erase(nil, Date.now.addingTimeInterval(-86400)) }
                        Divider()
                        Button("All time") { model.action = .erase(nil, .distantPast) }
                    }
                    .menuStyle(.button)
                }
                Spacer()
                Button("Newer") { model.turn(forward: false) }.disabled(model.loading || model.offset == 0)
                Button("Older") { model.turn(forward: true) }.disabled(!model.more)
            }
            .buttonStyle(.glass)
        }
        .padding(Theme.margin)
        .foregroundStyle(theme.ink)
        .frame(width: Theme.commandWidth, height: Theme.commandHeight)
        .background(theme.surface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library")
        .privacySensitive()
        .defaultFocus($focused, true)
        .task(id: model.revision) { await model.load() }
        .sheet(item: $model.action) { LibraryEditor(model: model, action: $0) }
    }
}

#if DEBUG
    #Preview("Empty") {
        LibraryView(model: LibraryBrowser(store: FakeLibraryStore(), space: UUID()), open: { _ in false }, close: {})
    }
#endif
