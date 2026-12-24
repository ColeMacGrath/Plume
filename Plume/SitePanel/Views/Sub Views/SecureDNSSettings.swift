import SwiftUI

/// Chooses whether Chromium looks up website addresses over an encrypted connection.
struct SecureDNSSettings: View {
    /// The app’s routing policy, which decides lookups while any rule applies.
    let proxy: ProxyController
    /// The shared choice.
    var choice = SecureDNS.shared
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        @Bindable var choice = choice
        let routed = proxy.configuration.isActive
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Secure DNS", systemImage: "network.badge.shield.half.filled").font(Theme.questionTitle)
            Toggle("Use secure DNS in Chromium", isOn: $choice.enabled)
                .disabled(routed)
                .accessibilityIdentifier("secureDNS")
            Text(
                "Encrypts the names Chromium looks up when your Mac’s DNS provider supports it. Otherwise Chromium uses ordinary DNS. WebKit always follows your Mac’s settings. This applies to every space."
            )
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            if routed {
                Label(
                    "You can’t change this while proxy rules or the kill switch are on. While a page follows them, Chromium uses no secure DNS.",
                    systemImage: "pause.circle"
                )
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("secureDNSStatus")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("Available") { SecureDNSSettings(proxy: ProxyController()).padding() }
    #Preview("Kill switch") {
        var rules = ProxyConfigurationSet.empty
        rules.manualKillSwitch = true
        return SecureDNSSettings(proxy: ProxyController(initial: rules)).padding()
    }
#endif
