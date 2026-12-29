import SwiftUI

/// A quiet sidebar reminder that a verified release waits for the next quit.
struct UpdateSign: View {
    @Environment(\.openWindow) private var openWindow

    /// Whether the running copy has a serious security problem that the release corrects.
    let critical: Bool

    var body: some View {
        // About shows the version and asks before Plume quits.
        Button(
            critical ? "Security update ready" : "Update ready",
            systemImage: critical ? "exclamationmark.shield.fill" : "arrow.down.circle.fill"
        ) { openWindow(id: "about") }
        .help(critical ? "Security update ready" : "Update ready")
        .accessibilityIdentifier("updateSign")
    }
}

#if DEBUG
    #Preview {
        VStack {
            UpdateSign(critical: false)
            UpdateSign(critical: true)
        }
        .padding(Theme.inset)
    }
#endif
