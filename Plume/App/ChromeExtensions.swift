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
    @State private var question: ChromeTabs.Request?

    func body(content: Content) -> some View {
        let store = ChromeStore.shared
        content
            .onChange(of: store.phase) { _, phase in
                if phase == .idle { presented = false } else if active { presented = true }
            }
            .task(id: active && page?.engine == .chromium) {
                // Chromium is already open, so looking for newer versions here starts nothing new.
                guard active, page?.engine == .chromium else { return }
                store.update(proxy: proxy)
                SecurityLists.shared.update(proxy: proxy)
            }
            .sheet(isPresented: $presented) { ChromeInstallView(store: store) }
            // Closing the extension’s popup gives this window the keyboard first, so both can bring up the question.
            .onChange(of: store.question) { ask(store) }
            .onChange(of: active) { ask(store) }
            .sheet(item: $question) { request in
                ChromeAccessRequest(request: request, icon: store.items.first { $0.id == request.id }?.icon) { agreed in
                    store.answer(request, agreed)
                }
            }
    }

    private func ask(_ store: ChromeStore) {
        if store.question == nil { question = nil } else if active, !presented { question = store.question }
    }
}
