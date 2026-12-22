import SwiftUI

/// Offers to add the extension on the visible Chrome Web Store page.
///
/// The store’s own button works only in Chrome, so Plume shows one that the page can’t press or imitate.
struct ChromeStoreOffer: View {
    /// The extension the page describes.
    let id: String
    /// The app’s installer.
    let store: ChromeStore
    /// The protection rules for this window’s space.
    let proxy: ProxyController?
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            if store.items.contains(where: { $0.id == id }) {
                Label("Added to Chromium", systemImage: "checkmark.circle")
            } else {
                Button("Add to Plume…", systemImage: "puzzlepiece.extension") { store.request(id, proxy: proxy) }
                    .buttonStyle(.glassProminent)
                    .disabled(store.phase != .idle)
                    .accessibilityIdentifier("addChromeExtension")
                Text("For Chromium tabs").font(.callout).foregroundStyle(theme.muted)
            }
        }
        .padding(Theme.inset)
        .transition(.opacity)
    }
}
