import AppKit
import SwiftUI

/// The single, non-restorable About window.
///
/// Closing it leaves an active update alone.
struct AboutWindow: View {
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// The same updater used on ordinary launch and quit.
    let updates: BrowserUpdates
    /// The ordinary session's shared routing policy, including when a private window has focus.
    let proxy: ProxyController

    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    private let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    private let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""

    var body: some View {
        VStack(spacing: Theme.margin) {
            VStack(spacing: Theme.compact) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().scaledToFit().frame(width: Theme.trafficLights, height: Theme.trafficLights)
                    .accessibilityHidden(true)
                Text(verbatim: "Plume").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Version \(version) · Build \(build)")
                    .font(Theme.body).fontWeight(.medium).monospacedDigit().foregroundStyle(theme.ink)
                    .accessibilityIdentifier("about-version")
            }
            UpdatePanel(status: updates.status, unfinished: updates.unfinished) {
                updates.check(proxy, requested: true)
            }
            if let checked = updates.checked {
                Text("Signed feed verified \(checked.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(theme.muted)
            } else {
                Text("No verified update check yet.").font(.callout).foregroundStyle(theme.muted)
            }
            if updates.chromiumWarning {
                Label(
                    "Security issue confirmed in this Chromium build. WebKit is recommended.",
                    systemImage: "exclamationmark.shield")
            }
            Text(verbatim: copyright).font(.callout).foregroundStyle(theme.muted)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(theme.ink)
        .frame(width: Theme.question)
        .fixedSize(horizontal: false, vertical: true)
        .padding(Theme.outer)
        .background {
            if !reduceTransparency {
                RadialGradient(
                    colors: [Theme.sun.opacity(0.22), .clear], center: .top,
                    startRadius: 0, endRadius: Theme.coast.height)
            }
        }
        .background(theme.surface)
        .onAppear { updates.check(proxy, requested: true) }
    }
}

#Preview {
    AboutWindow(updates: BrowserUpdates(), proxy: ProxyController())
}
