#if DEBUG
    import SwiftUI

    /// Shows the extension list with made-up extensions, for screenshots and interface tests without a network.
    ///
    /// Add `-preview-install YES` to see the question before a Chrome extension is added instead.
    struct ExtensionsSample: View {
        @State private var store = ChromeStore.sample(reviewing: Self.reviewing)
        private static var reviewing: Bool { UserDefaults.standard.bool(forKey: "preview-install") }

        var body: some View {
            if Self.reviewing {
                ChromeInstallView(store: store)
            } else {
                ExtensionsView(resolveHost: { nil }, chrome: store)
            }
        }
    }
#endif
