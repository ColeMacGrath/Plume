import SwiftUI

/// Offers the page to the app that belongs to its website.
struct OpenInApp: View {
    /// The name of the app.
    let name: String
    /// Who signed the app.
    let summary: String
    /// Whether the page is on its way.
    let opening: Bool
    /// Whether the last attempt failed.
    let failed: Bool
    /// Hands over the page.
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.compact) {
            Button(action: open) {
                Label("Open in \(name)", systemImage: "arrow.up.forward.app")
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .controlSize(Theme.panelControl)
            .font(Theme.body.weight(.medium))
            .disabled(opening)
            .accessibilityIdentifier("openInApp")
            Text(verbatim: summary)
                .font(Theme.note.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            if failed {
                Text("Couldn’t open the app. The page stays here.")
                    .fontWeight(.semibold)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("App") {
        OpenInApp(
            name: "Birdhouse", summary: "com.example.birdhouse · EXAMPLE123", opening: false, failed: false
        ) {}
        .padding().frame(width: 320)
    }
    #Preview("Long name, failed") {
        OpenInApp(
            name: "Birdhouse Meetings for Very Large Flocks", summary: "com.example.birdhouse · EXAMPLE123",
            opening: false, failed: true
        ) {}
        .padding().frame(width: 320)
    }
#endif
