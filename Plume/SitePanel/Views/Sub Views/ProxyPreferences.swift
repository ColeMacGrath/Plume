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
    @Environment(\.appearsActive) private var active
    @State private var confirmingReset = false
    @State private var serversExpanded = false
    @State private var rulesExpanded = false
    @State private var servicesExpanded = false
    @State private var confirmingCloud = false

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
                            !killSwitchArmed
                                ? "Proxy & Hard Kill Switch"
                                : controller.settling
                                    ? "Closing connections…" : "Kill Switch Armed · Zero Traffic Out",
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
                            // Turning it on never waits for another change.
                            .disabled(controller.busy && controller.configuration.manualKillSwitch)
                            .accessibilityIdentifier("manualKillSwitchToggle")
                        }
                    }
                    .animation(still ? nil : .smooth(duration: Theme.fade), value: killSwitchArmed)

                    if controller.lockedOut {
                        Text(
                            "Plume couldn’t verify the proxy settings. Browsing is paused until you restore or reset them."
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
                            "When a required proxy is unavailable, Plume pauses affected requests. Other apps and system services use their own connections."
                        )
                        .font(.callout)
                        .foregroundStyle(theme.muted)
                    }

                    if controller.saveFailed && !controller.lockedOut {
                        Text(
                            controller.configuration.manualKillSwitch
                                ? "The kill switch is on, but Plume couldn’t save it. Free up disk space and turn it on again before you quit."
                                : "Couldn’t save proxy settings. Previous verified rules remain active."
                        )
                        .font(.callout.weight(.medium))
                        .foregroundStyle(dangerColor)
                    }
                    Divider()
                    DisclosureGroup(isExpanded: $servicesExpanded) {
                        serviceOptions
                            .disabled(!controller.ready || controller.busy || controller.lockedOut)
                    } label: {
                        Text("Services while using a proxy")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { servicesExpanded.toggle() }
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
        .onAppear { controller.canAsk(true) }
        .onDisappear { controller.canAsk(false) }
        .confirmationDialog(
            "Reload open pages?",
            isPresented: Binding(
                get: { controller.interruption != nil && active },
                set: { if !$0 { controller.answerInterruption(false) } }),
            presenting: controller.interruption
        ) { _ in
            Button("Apply and Reload") { controller.answerInterruption(true) }
            Button("Cancel", role: .cancel) { controller.answerInterruption(false) }
        } message: { pages in
            Text(
                "This change reloads \(pages) open pages, because their connections still use the old route. Text you haven’t sent is lost, and calls end."
            )
        }
    }
    private var services: ProxyServices { controller.configuration.services ?? ProxyServices() }

    private var serviceOptions: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Text("All spaces").font(.headline)
            featureRow(.calls, "Calls and screen sharing", inherit: false)
            featureRow(.downloads, "Downloads", inherit: false)
            featureRow(.suggestions, "Search suggestions", inherit: false)
            featureRow(.safeBrowsing, "Google Safe Browsing", inherit: false)
            Text(
                "Both engines pause calls when they can’t verify the proxy route. Changing protection can close active pages. Save edits first."
            )
            .font(.callout).foregroundStyle(theme.muted)
            Divider()
            Text(verbatim: spaceName).font(.headline)
            featureRow(.calls, "Calls and screen sharing", inherit: true)
            featureRow(.downloads, "Downloads", inherit: true)
            featureRow(.suggestions, "Search suggestions", inherit: true)
            featureRow(.safeBrowsing, "Google Safe Browsing", inherit: true)
            Divider()
            Text("Across Plume").font(.headline)
            Picker(
                "Updates and security notices",
                selection: Binding(
                    get: { services.pauseUpdates ? "pause" : services.updateEndpoint?.uuidString ?? "auto" },
                    set: { value in
                        Task {
                            await controller.changeServices {
                                $0.pauseUpdates = value == "pause"
                                $0.updateEndpoint = UUID(uuidString: value)
                            }
                        }
                    }
                )
            ) {
                Text("Automatic route").tag("auto")
                Text("Pause while protected").tag("pause")
                ForEach(controller.configuration.endpoints) { endpoint in
                    Text(verbatim: endpoint.name).tag(endpoint.id.uuidString)
                }
                if let id = services.updateEndpoint, controller.configuration.endpoint(id: id) == nil {
                    Text("Missing proxy").tag(id.uuidString)
                }
            }
            if controller.ready && !controller.busy && controller.updateRoute() == nil {
                Text("Updates paused by routing rules.").font(.callout)
            }
            Toggle(
                "Let iCloud use the Mac’s connection",
                isOn: Binding(
                    get: { services.independentCloud },
                    set: { value in
                        if value {
                            confirmingCloud = true
                        } else {
                            Task { await controller.changeServices { $0.independentCloud = false } }
                        }
                    }
                )
            )
            .confirmationDialog("Use iCloud outside the browsing proxy?", isPresented: $confirmingCloud) {
                Button("Use Mac’s Connection") {
                    Task { await controller.changeServices { $0.independentCloud = true } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Apple may see your network address. The kill switch still pauses sync.")
            }
            Text("This does not enable sync. The kill switch always pauses Plume’s iCloud requests.")
                .font(.callout).foregroundStyle(theme.muted)
        }
        .padding(.vertical, Theme.compact)
    }

    private func featureRow(_ feature: RoutedFeature, _ label: LocalizedStringKey, inherit: Bool) -> some View {
        let global = services.paused[feature] ?? false
        let local = controller.configuration.spaceConfig(for: spaceID).paused?[feature]
        return Picker(
            label,
            selection: Binding(
                get: { inherit ? local : Optional(global) },
                set: { choice in
                    Task {
                        if inherit {
                            await controller.setOverride(feature, paused: choice, in: spaceID)
                        } else {
                            await controller.changeServices { $0.paused[feature] = choice }
                        }
                    }
                }
            )
        ) {
            if inherit {
                Text(global ? "Default (paused)" : "Default (verified route)").tag(Bool?.none)
            }
            Text("Use verified route").tag(Optional(false))
            Text("Pause").tag(Optional(true))
        }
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
