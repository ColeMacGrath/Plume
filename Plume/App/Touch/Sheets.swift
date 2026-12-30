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
                case .settings: SettingsSheet(stage: stage, sync: sync, path: [])
                case .setting(let page): SettingsSheet(stage: stage, sync: sync, path: [page])
                case .share(let url):
                    ShareSheet(url: url, page: page(at: url)).presentationDetents([.medium, .large])
                }
            }
            .spaceTint(stage.browser.space.color)
        }
        .fullScreenCover(item: $stage.game) { mode in GameView(mode: mode) { stage.game = nil } }
    }

    /// Returns the page on screen for Add to Home Screen, once Apple lets Plume be the default browser.
    private func page(at url: URL) -> Any? {
        #if PLUME_WEB_BROWSER
            return stage.browser.space.isPrivate ? nil : stage.browser.tab.document?.shared(as: url)
        #else
            return nil
        #endif
    }

    @ViewBuilder private func library(_ collection: LibraryCollection) -> some View {
        if !stage.browser.space.isPrivate, let source = LibraryAccess.ordinary(stage.browser.sessions) {
            LibrarySheet(stage: stage, collection: collection, source: source)
                // It lists one space, so another space on screen needs a new one.
                .id(ObjectIdentifier(stage.browser.tabs))
        } else {
            SceneMessage("Library unavailable", scene: .unavailable)
        }
    }
}
