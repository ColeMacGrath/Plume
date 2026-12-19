#if DEBUG
    import SwiftUI

    /// Shows the dedicated sign-in header with an offline article and no authentication request.
    struct SignInPreview: View {
        @State private var page = BrowserModel(
            engine: WebKitPage(
                restoration: PageRestoration(address: AddressInput.destination("tidewater.example")),
                simulated: UITestOptions.shore))
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            SignInWindow(browser: page, host: "tidewater.example", temporary: true) { dismiss() }
                .onDisappear { page.close() }
        }
    }
#endif
