import SwiftUI

/// Says how far the last verified check can be trusted and what else on this Mac needs an update.
struct UpdateNotices: View {
    @Environment(\.plumeTheme) private var theme
    @Environment(\.openURL) private var openURL

    /// The process’s one release check.
    let updates: BrowserUpdates

    var body: some View {
        VStack(spacing: Theme.inset) {
            if let checked = updates.checked {
                Text("Signed feed verified \(checked.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(theme.muted)
            } else {
                Text("No verified update check yet.").foregroundStyle(theme.muted)
            }
            if updates.outdated {
                Label(
                    "This update information is old. A newer Plume may exist.",
                    systemImage: "clock.badge.exclamationmark"
                )
                .accessibilityIdentifier("about-outdated")
            }
            if let version = updates.missingSystem {
                Label(
                    "macOS \(version) has security fixes this Mac doesn’t have yet, including those for WebKit.",
                    systemImage: "exclamationmark.shield"
                )
                .accessibilityIdentifier("about-system")
                if let settings = URL(
                    string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
                {
                    Button("Open Software Update…") { openURL(settings) }
                }
            }
            if updates.chromiumWarning {
                Label(
                    "Security issue confirmed in this Chromium build. WebKit is recommended.",
                    systemImage: "exclamationmark.shield")
            }
        }
        .font(.callout)
    }
}

#if DEBUG
    #Preview {
        UpdateNotices(updates: BrowserUpdates()).frame(width: Theme.question)
    }
#endif
