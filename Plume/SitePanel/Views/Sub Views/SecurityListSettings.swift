import SwiftUI

/// Chooses whether Plume fetches Chromium’s security list, and says who is contacted.
struct SecurityListSettings: View {
    /// The app’s routing policy, which can make updates wait.
    let proxy: ProxyController
    /// The shared choice and the time of the last check.
    var lists = SecurityLists.shared
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Label("Chromium security list", systemImage: "checkmark.shield").font(Theme.questionTitle)
            Toggle("Keep the list up to date", isOn: Binding(get: { lists.enabled }, set: { lists.enabled = $0 }))
                .accessibilityIdentifier("updateSecurityLists")
            Text(
                "Lets Chromium refuse websites whose certificates were withdrawn. While you use Chromium, Plume asks Google for a new list at most every six hours, or ten minutes after a failed try. Google sees your IP address, or your proxy’s, but not the websites you visit. This applies to every space."
            )
            .foregroundStyle(theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            if lists.enabled {
                Group {
                    if !SecurityLists.permitted(proxy) {
                        Label(
                            "Waiting. Your proxy rules or kill switch don’t leave one route that every space allows.",
                            systemImage: "pause.circle")
                    } else if let checked = lists.checked {
                        Label(
                            "Last checked \(checked, format: .dateTime.day().month().hour().minute())",
                            systemImage: "checkmark.circle")
                    } else {
                        Label("Plume checks the next time you use Chromium.", systemImage: "clock")
                    }
                }
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("securityListStatus")
                if lists.delivery == .refused || lists.delivery == .late {
                    Label(
                        "Chromium didn’t confirm that it received the list. Plume offers it again when Chromium next starts.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("securityListDelivery")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if DEBUG
    #Preview("Not checked yet") { SecurityListSettings(proxy: ProxyController()).padding() }
    #Preview("Waiting") {
        var rules = ProxyConfigurationSet.empty
        rules.manualKillSwitch = true
        return SecurityListSettings(proxy: ProxyController(initial: rules)).padding()
    }
#endif
