import SwiftUI

/// Reports a slow search for installed extensions without flashing during a fast one.
struct ExtensionSearch: View {
    @State private var slow = false

    var body: some View {
        ProgressView("Looking for extensions…")
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            .opacity(slow ? 1 : 0)
            .accessibilityHidden(!slow)
            .task {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                slow = true
            }
    }
}
