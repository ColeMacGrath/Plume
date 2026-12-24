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
    @State private var withdrawn: [ChromeStore.Item] = []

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
            .onChange(of: active) {
                ask(store)
                tell(store)
            }
            .onChange(of: store.withdrawn) { tell(store) }
            .alert(
                "Plume turned off \(withdrawn.map { "“\($0.details.name)”" }.formatted())",
                isPresented: Binding(get: { !withdrawn.isEmpty }, set: { if !$0 { withdrawn = [] } })
            ) {
                Button("OK", role: .cancel) { store.acknowledgeWithdrawal() }
            } message: {
                if withdrawn.contains(where: { $0.withdrawal == .harmful }) {
                    Text(
                        "The Chrome Web Store says it can harm you. What it saved stays until you remove it in Settings → Extensions."
                    )
                } else {
                    Text(
                        "The Chrome Web Store no longer offers it. What it saved is still here, and you can turn it on again in Settings → Extensions."
                    )
                }
            }
            .sheet(item: $question) { request in
                ChromeAccessRequest(request: request, icon: store.items.first { $0.id == request.id }?.icon) { agreed in
                    store.answer(request, agreed)
                }
            }
    }

    // Only the window in use says it, once.
    private func tell(_ store: ChromeStore) {
        withdrawn = active ? store.withdrawn : []
    }

    private func ask(_ store: ChromeStore) {
        if store.question == nil { question = nil } else if active, !presented { question = store.question }
    }
}
