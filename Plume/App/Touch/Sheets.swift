import SwiftUI

/// The pages of the app that need the whole screen.
struct StageSheets: ViewModifier {
    /// The window.
    @Bindable var stage: Stage
    /// The state of iCloud sync.
    let sync: SyncModel

    func body(content: Content) -> some View {
        content.sheet(item: $stage.sheet) { sheet in
            Group {
                switch sheet {
                case .downloads: DownloadsSheet(model: stage.downloads)
                case .history: library(.history)
                case .bookmarks: library(.bookmarks)
                case .archive: library(.archive)
                case .spaces: SpacesSheet(stage: stage)
                case .settings: SettingsSheet(stage: stage, sync: sync)
                case .share(let url): ShareSheet(url: url).presentationDetents([.medium, .large])
                }
            }
            .tint(stage.browser.space.color)
        }
    }

    @ViewBuilder private func library(_ collection: LibraryCollection) -> some View {
        if !stage.browser.space.isPrivate, let source = LibraryAccess.ordinary(stage.browser.sessions) {
            LibrarySheet(stage: stage, collection: collection, source: source)
        } else {
            ContentUnavailableView("Library unavailable", systemImage: "exclamationmark.triangle")
        }
    }
}
