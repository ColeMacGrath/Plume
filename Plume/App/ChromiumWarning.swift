import SwiftUI

/// A signed advisory never changes a default or transfers an existing session.
struct ChromiumWarning: View {
    /// The tab with the affected Chromium build.
    let browser: BrowserModel
    /// Checks the current selection and advisory before replacing a document.
    let current: () -> Bool
    @State private var reviewing = false
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label(
                "Security issue confirmed in this Chromium build. WebKit is recommended.",
                systemImage: "exclamationmark.shield")
            Button("Reopen in WebKit…") { reviewing = true }
                .disabled(!browser.canSwapEngine)
                .confirmationDialog("Reopen in WebKit?", isPresented: $reviewing) {
                    Button("Reopen in WebKit") {
                        Task { busy = !(await browser.reopenInWebKit(while: current)) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("WebKit requests this page again. Sign-ins and form edits stay with Chromium.")
                }
            if busy { Text("Finish calls, edits and downloads before reopening this page.") }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.inset)
    }
}
