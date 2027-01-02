import SwiftUI

/// The periods of history that a person can clear.
///
/// Each choice asks first.
struct EraseHistoryMenu: View {
    /// The library on screen.
    let model: LibraryBrowser

    var body: some View {
        Menu("Clear history", systemImage: "trash") {
            Button("Last hour") { erase(since: .now.addingTimeInterval(-3600)) }
            Button("Last 24 hours") { erase(since: .now.addingTimeInterval(-86400)) }
            Divider()
            Button("All time", role: .destructive) { erase(since: .distantPast) }
        }
    }

    private func erase(since start: Date) { model.action = .erase(nil, start) }
}

#if DEBUG
    #Preview { EraseHistoryMenu(model: LibraryBrowser(store: FakeLibraryStore(), space: UUID())) }
#endif
