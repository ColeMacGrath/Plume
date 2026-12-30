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
            let item = store.items.first { $0.id == id }
            if item?.removing == true {
                Label("Plume hasn’t finished removing it", systemImage: "clock")
            } else if let item, item.offer == nil, !store.missing.contains(id) {
                Label("Added to Chromium", systemImage: "checkmark.circle")
            } else {
                Button(
                    item?.offer == nil ? "Add to Plume…" : "Review Update…", systemImage: "puzzlepiece.extension"
                ) { store.request(id, proxy: proxy) }
                .prominent()
                .disabled(store.phase != .idle)
                .accessibilityIdentifier("addChromeExtension")
                Text("For Chromium tabs").font(.callout).foregroundStyle(theme.muted)
            }
        }
        .padding(Theme.inset)
        .transition(.opacity)
    }
}
