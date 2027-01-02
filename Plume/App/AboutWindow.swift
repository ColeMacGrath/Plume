import AppKit
import SwiftUI

/// The single, non-restorable About window.
///
/// Closing it leaves an active update alone. The App Store version shows no updater, because the store updates it.
struct AboutWindow: View {
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    #if !PLUME_STORE
        /// The same updater used on ordinary launch and quit.
        let updates: BrowserUpdates
        /// The ordinary session's shared routing policy, including when a private window has focus.
        let proxy: ProxyController
    #endif

    // The direct download adds a number for Chromium updates. Other builds have only the version of Plume itself.
    private let version =
        Bundle.main.infoDictionary?["PlumeRelease"] as? String
        ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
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
            #if !PLUME_STORE
                UpdatePanel(
                    status: updates.status, unfinished: updates.unfinished, outdated: updates.outdated,
                    critical: updates.critical, restart: updates.restart
                ) {
                    updates.check(proxy, requested: true)
                }
                UpdateNotices(updates: updates)
            #endif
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
                    startRadius: 0, endRadius: Theme.banner)
            }
        }
        .background(theme.surface)
        #if !PLUME_STORE
            .onAppear { updates.check(proxy, requested: true) }
        #endif
    }
}

#if DEBUG
    #Preview {
        #if PLUME_STORE
            AboutWindow()
        #else
            AboutWindow(updates: BrowserUpdates(), proxy: ProxyController())
        #endif
    }
#endif
