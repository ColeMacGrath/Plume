import SwiftUI

/// Scopes a private session to a single nonrestoring scene.
struct PrivateWindow: View {
    /// The session registry for quit decisions, proxy enforcement and hardening defaults.
    let sessions: WindowSessions
    @State private var temporary: PrivateSession
    @Environment(\.plumeTheme) private var theme

    /// Creates a private window bound to global proxy kill-switch enforcement without persistent storage.
    ///
    /// - Parameter sessions: Ordinary registry supplying quit coordination and global proxy rules.
    init(sessions: WindowSessions) {
        self.sessions = sessions
        _temporary = State(
            initialValue: PrivateSession(proxy: sessions.proxy, hardening: sessions.preferences?.privateHardening))
    }

    var body: some View {
        VStack(spacing: 0) {
            MainWindow(sessions: sessions, temporary: temporary).modifier(SearchEngineQuestion())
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
