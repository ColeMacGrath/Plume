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
                .onChange(of: page.phase, initial: true) { askForLocalApp() }
                .onDisappear { page.close() }
        }

        /// Asks about a made-up app on this Mac.
        ///
        /// The argument’s value chooses its answer and nothing is sent.
        private func askForLocalApp() {
            guard page.phase == .ready, page.navigation.loopback == nil,
                let reply = UserDefaults.standard.string(forKey: "uitest-local-sign-in"),
                let request = URL(
                    string: "https://tidewater.example/authorize?response_type=code&state=sample_state_12345"
                        + "&redirect_uri=http%3A%2F%2Flocalhost%3A54545%2Fcallback"),
                let answer = URL(string: "http://localhost:54545/callback?code=sample&state=sample_state_12345")
            else { return }
            page.navigation.finishAuthentication = { _ in false }
            page.navigation.handOver = { _, _ in reply == "accepted" ? .accepted(next: nil) : .silent }
            page.navigation.loopback = LoopbackReturn(request)
            _ = page.navigation.returnToLocalApp(answer, open: nil)
        }
    }
#endif
