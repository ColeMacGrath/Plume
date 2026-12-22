import SwiftUI

/// Shows the icon macOS uses for the app that contains an extension.
struct ExtensionIcon: View {
    /// The containing app in Applications.
    let application: URL

    var body: some View {
        // The system draws this icon outside Plume, the same way as in the Finder.
        Image(nsImage: NSWorkspace.shared.icon(forFile: application.path(percentEncoded: false)))
            .resizable()
            .frame(width: Theme.badge, height: Theme.badge)
            .accessibilityHidden(true)
    }
}
