import SwiftUI

/// Shows actions only for providers in a usable state on the visible page.
struct ExtensionButtons: View {
    /// The regular space's extension controller.
    let host: ExtensionHost
    /// The active document window.
    let window: UUID
    /// Opens a verified provider’s own settings in the same window.
    let options: (BrowserAddon) async -> Bool
    /// Selects Extensions in the app’s Settings window.
    let manage: () -> Void

    var body: some View {
        let loaded = BrowserAddon.allCases.filter { addon in
            if case .loaded = host.states[addon] { return true }
            return false
        }
        if loaded.isEmpty {
            Button("Extensions", systemImage: "puzzlepiece.extension") { manage() }
                .help("Extensions")
        } else {
            Menu {
                ForEach(loaded, id: \.self) { addon in
                    Button {
                        host.perform(addon, in: window) { [options] in await options(addon) }
                    } label: {
                        Text(verbatim: addon.name)
                    }
                }
                ForEach(loaded.filter(host.hasOptions), id: \.self) { addon in
                    Button {
                        Task { await options(addon) }
                    } label: {
                        Label("Settings for \(addon.name)", systemImage: "gearshape")
                    }
                }
                Divider()
                Button("Extensions") { manage() }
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
