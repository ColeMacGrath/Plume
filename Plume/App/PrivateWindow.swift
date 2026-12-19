import SwiftUI

/// Scopes a private session to a single nonrestoring scene.
struct PrivateWindow: View {
    /// The session registry for shared quit decisions only.
    let sessions: WindowSessions
    @State private var temporary = PrivateSession()
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            MainWindow(sessions: sessions, temporary: temporary)
            if temporary.downloads.unfinished {
                Label(
                    "Closing this window stops unfinished downloads. Saved files stay on disk.",
                    systemImage: "arrow.down.circle"
                )
                .font(Theme.body)
                .foregroundStyle(theme.ink)
                .padding(Theme.gap)
                .frame(maxWidth: .infinity)
                .background(theme.surface)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Private window")
        .accessibilityIdentifier("privateWindow")
        .autocorrectionDisabled()
        .privacySensitive()
        .containerBackground(.clear, for: .window)
    }
}
