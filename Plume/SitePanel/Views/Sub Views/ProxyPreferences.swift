import SwiftUI

/// Native Proxy & Kill Switch configuration pane embedded inside Settings → Privacy.
struct ProxyPreferences: View {
    /// Shared proxy controller governing all spaces and private windows.
    let controller: ProxyController
    /// Currently selected ordinary space identifier.
    let spaceID: UUID
    /// Display name of the inspected space.
    let spaceName: String
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var confirmingReset = false
    @State private var serversExpanded = false
    @State private var rulesExpanded = false

    private var killSwitchArmed: Bool {
        controller.lockedOut || controller.configuration.manualKillSwitch
    }

    private var dangerColor: Color {
        theme.dark
            ? Color(.sRGB, red: 1.0, green: 0.48, blue: 0.48)
            : Color(.sRGB, red: 0.68, green: 0.08, blue: 0.08)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            GroupBox {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    HStack(alignment: .center, spacing: Theme.gap) {
                        Label(
                            killSwitchArmed ? "Kill Switch Armed · Zero Traffic Out" : "Proxy & Hard Kill Switch",
                            systemImage: killSwitchArmed ? "shield.slash.fill" : "network.badge.shield.half.filled"
                        )
                        .font(Theme.questionTitle)
                        .foregroundStyle(killSwitchArmed ? dangerColor : theme.ink)
                        Spacer()
                        if !controller.lockedOut {
                            Toggle(
                                "Block all traffic",
                                isOn: Binding(
                                    get: { controller.configuration.manualKillSwitch },
                                    set: { armed in
                                        Task { await controller.setManualKillSwitch(armed) }
                                    }
                                )
                            )
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(controller.busy)
                            .accessibilityIdentifier("manualKillSwitchToggle")
                        }
                    }
                    .animation(still ? nil : .smooth(duration: Theme.fade), value: killSwitchArmed)

                    if controller.lockedOut {
                        Text(
                            "Encrypted proxy settings couldn’t be verified. All remote traffic is blocked so nothing leaks directly."
                        )
                        .font(.callout.weight(.medium))
                        if confirmingReset {
                            HStack(spacing: Theme.gap) {
                                Button("Cancel") { confirmingReset = false }
                                Button("Reset Proxy Settings", role: .destructive) {
                                    confirmingReset = false
                                    Task { await controller.resetAfterLockout() }
                                }
                            }
                        } else {
                            Button("Reset Proxy Settings…", role: .destructive) {
                                confirmingReset = true
                            }
                        }
                    } else if controller.configuration.manualKillSwitch {
                        Text("Every non-local connection across all spaces and private windows is blocked locally.")
                            .font(.callout)
                            .foregroundStyle(theme.muted)
                    } else {
                        Text(
                            "Every forced proxy rule fails closed with zero fallback to direct connections. If a proxy is unreachable, no traffic leaves this Mac."
                        )
                        .font(.callout)
                        .foregroundStyle(theme.muted)
                    }

                    if controller.saveFailed && !controller.lockedOut {
                        Text("Couldn’t save proxy settings. Previous verified rules remain active.")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(dangerColor)
                    }
                    Divider()
                    DisclosureGroup(isExpanded: $serversExpanded) {
                        ProxyServerSection(controller: controller)
                    } label: {
                        Text("Proxy servers")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { serversExpanded.toggle() }
                    }
                    Divider()
                    DisclosureGroup(isExpanded: $rulesExpanded) {
                        ProxyRulesSection(controller: controller, spaceID: spaceID, spaceName: spaceName)
                    } label: {
                        Text("Routing & kill-switch rules")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { rulesExpanded.toggle() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.inset)
            }
        }
        .task { await controller.load() }
    }
}

#if DEBUG
    #Preview("Configured") {
        let server = ProxyEndpoint(name: "Corp Proxy", scheme: .http, host: "127.0.0.1", port: 9090)
        var set = ProxyConfigurationSet()
        set.endpoints = [server]
        if let rule = ProxyRule(rawPattern: "corp.example", action: .proxy(server.id)) {
            set.globalRules = [rule]
        }
        return ScrollView {
            ProxyPreferences(controller: ProxyController(initial: set), spaceID: UUID(), spaceName: "Personal")
                .padding()
        }
        .frame(width: 680, height: 520)
    }
    #Preview("Kill switch armed") {
        var set = ProxyConfigurationSet()
        set.manualKillSwitch = true
        return ScrollView {
            ProxyPreferences(controller: ProxyController(initial: set), spaceID: UUID(), spaceName: "Personal")
                .padding()
        }
        .frame(width: 680, height: 420)
    }
#endif
