#if DEBUG && !PLUME_STORE
    import SwiftUI

    /// Shows the extension list with made-up extensions, for screenshots and interface tests without a network.
    ///
    /// Add `-preview-install YES` to see the question before a Chrome extension is added instead, or
    /// `-preview-access YES` for an installed one that asks for more.
    struct ExtensionsSample: View {
        @State private var store = ChromeStore.sample(reviewing: Self.reviewing)
        @State private var answer: Bool?
        private static var reviewing: Bool { UserDefaults.standard.bool(forKey: "preview-install") }
        private static var asking: Bool { UserDefaults.standard.bool(forKey: "preview-access") }

        var body: some View {
            if Self.reviewing {
                ChromeInstallView(store: store)
            } else if Self.asking, let item = store.items.first {
                if let answer {
                    Text(verbatim: answer ? "Allowed" : "Refused")
                } else {
                    ChromeAccessRequest(
                        request: ChromeTabs.Request(
                            client: item.details, permissions: ["downloads", "notifications"],
                            origins: ["https://garden.example/*"]),
                        icon: nil
                    ) { answer = $0 }
                }
            } else {
                ExtensionsView(resolveHost: { nil }, chrome: store)
            }
        }
    }
#endif
