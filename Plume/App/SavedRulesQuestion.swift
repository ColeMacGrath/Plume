#if PLUME_STORE && os(macOS)
    import SwiftUI

    /// Asks once whether to browse without the proxy rules that the version from the website saved.
    ///
    /// Those rules can’t apply here, and dropping them in silence could show the person’s address to sites. Nothing
    /// opens until they answer.
    struct SavedRulesQuestion: ViewModifier {
        /// Holds every page until the answer.
        let routing: ProxyController

        func body(content: Content) -> some View {
            // The system closes the alert on every answer. Only a decision to browse stops it from returning.
            content.alert(
                "Your proxy rules don’t work in this version",
                isPresented: Binding(get: { routing.closed }, set: { _ in })
            ) {
                Button("Quit Plume", role: .cancel) { NSApplication.shared.terminate(nil) }
                Button("Browse Without Proxy") { routing.browseDirectly() }
            } message: {
                Text(
                    "Plume from the App Store connects directly, so sites can see your address. Your rules stay saved for the version from Plume’s website."
                )
            }
        }
    }
#endif
