import SwiftUI

/// Connects one ordinary window to the Chrome extensions installed in Plume.
///
/// Only the front window shows the installation, so a page in another window can’t bring it up.
struct ChromeExtensions: ViewModifier {
    /// The displayed document.
    let page: PageNavigation?
    /// Whether this ordinary browser window owns keyboard focus.
    let active: Bool
    /// The protection rules for this window’s space.
    let proxy: ProxyController?

    @State private var presented = false

    func body(content: Content) -> some View {
        let store = ChromeStore.shared
        content
            .onChange(of: store.phase) { _, phase in
                if phase == .idle { presented = false } else if active { presented = true }
            }
            .task(id: active && page?.engine == .chromium) {
                // Chromium is already open, so looking for newer versions here starts nothing new.
                if active, page?.engine == .chromium { store.update(proxy: proxy) }
            }
            .sheet(isPresented: $presented) { ChromeInstallView(store: store) }
    }
}
