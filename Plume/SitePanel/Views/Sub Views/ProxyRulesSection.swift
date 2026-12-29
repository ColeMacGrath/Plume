import SwiftUI

/// Configures space routing mode and global or per-space proxy kill-switch rules.
struct ProxyRulesSection: View {
    /// Shared proxy controller storing global and per-space rules.
    let controller: ProxyController
    /// Currently inspected ordinary space identifier.
    let spaceID: UUID
    /// Display name of the inspected space.
    let spaceName: String
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var scopeIsGlobal = false
    @State private var draft = ProxyRuleDraft()
    @State private var feedbackMessage: String?
    @FocusState private var editingPattern: Bool

    private var endpoints: [ProxyEndpoint] { controller.configuration.endpoints }
    private var spaceConfig: SpaceProxyConfig { controller.configuration.spaceConfig(for: spaceID) }
    private var activeScope: ProxyRuleScope { scopeIsGlobal ? .global : .space(spaceID) }
    private var displayedRules: [ProxyRule] {
        scopeIsGlobal ? controller.configuration.globalRules : spaceConfig.rules
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            HStack(spacing: Theme.gap) {
                Text("Space mode")
                    .fontWeight(.medium)
                Spacer()
                ChoiceMenu(selected: modeIndex) {
                    ForEach(SpaceProxyMode.allCases, id: \.self) { mode in
                        Button {
                            updateSpaceMode(mode)
                        } label: {
                            Text(verbatim: mode.title)
                        }
                    }
                } label: {
                    Text(verbatim: spaceConfig.mode.title)
                }
                .disabled(controller.busy || controller.lockedOut)
                .accessibilityLabel("Space proxy mode")
                .accessibilityIdentifier("spaceProxyMode")
            }
            if spaceConfig.mode == .allTraffic {
                HStack(spacing: Theme.gap) {
                    Text("Space proxy server")
                        .fontWeight(.medium)
                    Spacer()
                    ChoiceMenu(selected: defaultEndpointIndex) {
                        Button("None (Fail closed)") {
                            updateDefaultEndpoint(nil)
                        }
                        ForEach(endpoints) { endpoint in
                            Button {
                                updateDefaultEndpoint(endpoint.id)
                            } label: {
                                Text(verbatim: "\(endpoint.name) (\(endpoint.displayAddress))")
                            }
                        }
                    } label: {
                        Text(verbatim: defaultEndpointTitle)
                    }
                    .disabled(controller.busy || controller.lockedOut)
                    .accessibilityLabel("Space default proxy")
                }
                if controller.configuration.endpoint(id: spaceConfig.defaultEndpointID) == nil {
                    Label(
                        "No proxy server selected. All non-local traffic in this space is blocked until you choose one.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.orange)
                }
                Toggle(
                    "Connect directly to this Mac (localhost)",
                    isOn: Binding(
                        get: { spaceConfig.bypassLocalhost },
                        set: { updateLocal(bypass: $0, names: spaceConfig.allowsLocalNames == true) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(controller.busy || controller.lockedOut)
                Toggle(
                    "Allow local network names",
                    isOn: Binding(
                        get: { spaceConfig.allowsLocalNames == true },
                        set: { updateLocal(bypass: spaceConfig.bypassLocalhost, names: $0) }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(controller.busy || controller.lockedOut)
                .accessibilityIdentifier("allowsLocalNames")
                Text(
                    "Names such as nas, router and printer.local connect directly. On a network you don’t trust, someone can answer to such a name."
                )
                .font(.callout)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: Theme.gap) {
                Text("Rule scope")
                    .fontWeight(.medium)
                Spacer()
                ChoiceMenu(selected: scopeIsGlobal ? 1 : 0) {
                    Button {
                        scopeIsGlobal = false
                    } label: {
                        Text(verbatim: spaceName)
                    }
                    Button("All Spaces & Private") {
                        scopeIsGlobal = true
                    }
                } label: {
                    Text(verbatim: scopeIsGlobal ? String(localized: "All Spaces & Private") : spaceName)
                }
                .accessibilityLabel("Rule scope")
                .accessibilityIdentifier("proxyRuleScope")
            }
            Text(
                scopeIsGlobal
                    ? "Global rules apply to every space, private window, preview, and local HTML file."
                    : "Rules here apply to \(spaceName). Paste domains, URLs, .tokens, *-globs, subpaths, or CIDRs."
            )
            .font(.callout)
            .foregroundStyle(theme.ink)
            if displayedRules.contains(where: \.widensPath) {
                Text(
                    "A path that uses a proxy sends its whole website through that proxy. A blocked path blocks only that path."
                )
                .font(.callout)
                .foregroundStyle(theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Theme.gap) {
                TextField(
                    "corp.example, .internal, *-api.example.com, 192.0.2.0/24",
                    text: $draft.patterns
                )
                .textFieldStyle(.roundedBorder)
                .focused($editingPattern)
                .accessibilityLabel("Proxy rule patterns")
                .accessibilityIdentifier("proxyRulePatternInput")
                .onSubmit { addRules() }

                let choices = actionChoices
                HStack(spacing: Theme.gap) {
                    ChoiceMenu(selected: choices.firstIndex { $0.action == draft.action }) {
                        ForEach(choices, id: \.action) { choice in
                            Button {
                                draft.choose(choice.action)
                            } label: {
                                Text(verbatim: choice.label)
                            }
                        }
                    } label: {
                        Text(
                            verbatim: choices.first { $0.action == draft.action }?.label
                                ?? String(localized: "Choose an action"))
                    }
                    .disabled(controller.busy || controller.lockedOut)
                    .accessibilityLabel("Rule action")
                    Spacer()
                    Button("Add rules") { addRules() }
                        .prominent()
                        .disabled(!canAdd)
                        .accessibilityIdentifier("addProxyRules")
                }
                if let feedbackMessage {
                    Text(verbatim: feedbackMessage)
                        .font(.callout)
                        .foregroundStyle(theme.muted)
                        .transition(.opacity)
                }
            }
            .animation(still ? nil : .smooth(duration: Theme.fade), value: feedbackMessage)

            if displayedRules.isEmpty {
                Text("No rules in this scope.")
                    .foregroundStyle(theme.muted)
            } else {
                ForEach(displayedRules) { rule in
                    Divider()
                    HStack(spacing: Theme.gap) {
                        Toggle(
                            "Enable \(rule.pattern)",
                            isOn: Binding(
                                get: { rule.enabled },
                                set: { _ in
                                    Task { await controller.toggleRule(rule.id, scope: activeScope) }
                                }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(controller.busy || controller.lockedOut)
                        VStack(alignment: .leading, spacing: Theme.compact) {
                            HStack(spacing: Theme.gap) {
                                Text(verbatim: rule.pattern)
                                    .font(Theme.host)
                                    .opacity(rule.enabled ? 1 : 0.55)
                                    .textSelection(.enabled)
                                Text(verbatim: rule.kind.label)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, Theme.status)
                                    .padding(.vertical, Theme.hair)
                                    .background(theme.field, in: Capsule())
                            }
                            Text(verbatim: actionSummary(for: rule.action))
                                .font(.callout)
                                .foregroundStyle(theme.muted)
                        }
                        Spacer(minLength: Theme.gap)
                        Button("Remove", role: .destructive) {
                            Task { await controller.removeRule(rule.id, scope: activeScope) }
                        }
                        .disabled(controller.busy || controller.lockedOut)
                        .accessibilityHint(Text(verbatim: rule.pattern))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.inset)
        .onChange(of: endpoints.isEmpty, initial: true) { draft.suggest(from: endpoints) }
    }

    /// The button and Return follow the same conditions.
    private var canAdd: Bool {
        !controller.busy && !controller.lockedOut && draft.isValid(among: endpoints)
            && !draft.patterns.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var modeIndex: Int {
        SpaceProxyMode.allCases.firstIndex(of: spaceConfig.mode) ?? 1
    }

    private var defaultEndpointIndex: Int {
        guard let id = spaceConfig.defaultEndpointID,
            let idx = endpoints.firstIndex(where: { $0.id == id })
        else { return 0 }
        return idx + 1
    }

    private var defaultEndpointTitle: String {
        if let id = spaceConfig.defaultEndpointID, let endpoint = controller.configuration.endpoint(id: id) {
            return "\(endpoint.name) (\(endpoint.displayAddress))"
        }
        return String(localized: "None (Fail closed)")
    }

    private var actionChoices: [(label: String, action: ProxyRuleAction)] {
        var choices: [(String, ProxyRuleAction)] = endpoints.map { endpoint in
            (String(localized: "Force via \(endpoint.name)"), .proxy(endpoint.id))
        }
        choices.append((String(localized: "Block locally"), .block))
        choices.append((String(localized: "Direct (bypass proxy)"), .direct))
        return choices
    }

    private func actionSummary(for action: ProxyRuleAction) -> String {
        switch action {
        case .proxy(let id):
            if let endpoint = controller.configuration.endpoint(id: id) {
                return String(localized: "Force via \(endpoint.name) (\(endpoint.displayAddress)) · Fail-closed")
            }
            return String(localized: "Missing proxy server · Blocking all matching traffic")
        case .block:
            return String(localized: "Block locally · Zero traffic out")
        case .direct:
            return String(localized: "Direct connection")
        }
    }

    private func updateLocal(bypass: Bool, names: Bool) {
        Task {
            await controller.setSpacePolicy(
                mode: spaceConfig.mode, defaultEndpointID: spaceConfig.defaultEndpointID, bypassLocalhost: bypass,
                allowsLocalNames: names, for: spaceID)
        }
    }

    private func updateSpaceMode(_ mode: SpaceProxyMode) {
        let defaultID = spaceConfig.defaultEndpointID ?? endpoints.first?.id
        Task {
            await controller.setSpacePolicy(
                mode: mode,
                defaultEndpointID: defaultID,
                bypassLocalhost: spaceConfig.bypassLocalhost,
                for: spaceID
            )
        }
    }

    private func updateDefaultEndpoint(_ id: UUID?) {
        Task {
            await controller.setSpacePolicy(
                mode: spaceConfig.mode,
                defaultEndpointID: id,
                bypassLocalhost: spaceConfig.bypassLocalhost,
                for: spaceID
            )
        }
    }

    private func addRules() {
        guard canAdd, let action = draft.action else { return }
        let raw = draft.patterns, scope = activeScope
        editingPattern = false
        Task {
            let result = await controller.addRules(from: raw, action: action, scope: scope)
            if result.added > 0 { draft.finish(raw) }
            if result.added > 0 && result.rejected.isEmpty {
                feedbackMessage = String(localized: "Added \(result.added) rules.")
            } else if result.added > 0 {
                feedbackMessage = String(
                    localized: "Added \(result.added) rules. Skipped: \(result.rejected.joined(separator: ", "))"
                )
            } else if !result.rejected.isEmpty {
                feedbackMessage = String(
                    localized: "Skipped invalid or self-blocking patterns: \(result.rejected.joined(separator: ", "))"
                )
            } else {
                feedbackMessage = String(localized: "Those rules are already configured.")
            }
        }
    }
}

#if DEBUG
    #Preview("Rules") {
        let server = ProxyEndpoint(name: "Corp Proxy", scheme: .http, host: "127.0.0.1", port: 9090)
        var set = ProxyConfigurationSet()
        set.endpoints = [server]
        if let r1 = ProxyRule(rawPattern: "corp.example", action: .proxy(server.id)),
            let r2 = ProxyRule(rawPattern: ".internal", action: .proxy(server.id))
        {
            set.globalRules = [r1, r2]
        }
        return GroupBox {
            ProxyRulesSection(controller: ProxyController(initial: set), spaceID: UUID(), spaceName: "Personal")
        }
        .padding()
        .frame(width: 660)
    }
#endif
