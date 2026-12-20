import SwiftUI

/// A compact native control above the document, including in a full-screen Mac window.
struct AssistantControls: View {
    /// The visible session, with no stored automation preference.
    let session: BrowserAssistant
    /// The verified identity or explicit transport warning.
    let location: PageLocation
    /// Disconnects the client.
    let end: () -> Void
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        HStack(spacing: Theme.inset) {
            if session.waiting {
                Text("Review in Plume").font(.headline)
            } else {
                Text(verbatim: "MCP").font(Theme.body.bold()).accessibilityLabel("Automatic browsing")
            }
            SiteIdentity(location: location)
                .fontWeight(.medium)
                .frame(maxWidth: Theme.question)
            Button("Ask every time", systemImage: "pause.fill", action: session.askEveryTime)
                .labelStyle(.iconOnly)
                .help("Ask every time")
                .accessibilityIdentifier("manualAssistant")
            Button("Stop", systemImage: "stop.circle.fill", action: end)
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(.red)
                .help("End session")
                .accessibilityIdentifier("endSession")
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(.plain)
        .foregroundStyle(theme.ink)
        .padding(.horizontal, Theme.group)
        .padding(.vertical, Theme.gap)
        .background {
            // Keep the controls readable regardless of the document underneath.
            Capsule().fill(theme.surface)
                .overlay { Capsule().strokeBorder(theme.divider, lineWidth: Theme.rule) }
                .shadow(color: theme.shadow, radius: Theme.gap, y: Theme.compact)
        }
        .padding(Theme.inset)
    }
}

#if DEBUG
    #Preview {
        AssistantControls(
            session: BrowserAssistant(proxy: ProxyController(), authorized: { true }),
            location: FakePage.website(secure: true, long: true).navigation.location, end: {})
    }
#endif
