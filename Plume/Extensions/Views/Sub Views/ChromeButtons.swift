import SwiftUI

/// Opens the Chrome extensions that work on the visible Chromium page.
struct ChromeButtons: View {
    /// The app’s installer.
    let store: ChromeStore
    /// The visible page.
    let page: PageNavigation
    /// Opens an extension’s popup, or tells it about the click when it has none.
    let open: (ChromeExtension) -> Void
    /// Selects Extensions in the app’s Settings window.
    let manage: () -> Void

    var body: some View {
        if store.items.isEmpty {
            Button("Extensions", systemImage: "puzzlepiece.extension") { manage() }
                .help("Extensions")
        } else {
            Menu {
                // Built when the menu opens, so badges are current without observing every page.
                ForEach(store.items) { item in
                    let button = ChromeTabs.shared.button(item.details, on: page)
                    Button {
                        open(item.details)
                    } label: {
                        Text(verbatim: item.details.name)
                        if !button.badge.isEmpty { Text(verbatim: button.badge) }
                    }
                    .disabled(!button.enabled)
                }
                Divider()
                Button("Manage Extensions…") { manage() }
            } label: {
                Label("Extensions", systemImage: "puzzlepiece.extension")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Extensions")
        }
    }
}
