import SwiftUI

/// Manages reusable proxy server definitions and optional non-forced local intercept routing.
struct ProxyServerSection: View {
    /// Shared proxy controller holding endpoints and on-demand probe results.
    let controller: ProxyController
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var name = ""
    @State private var scheme: ProxyScheme = .http
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showCredentials = false
    @State private var formError = false
    @FocusState private var editingServer: Bool

    private var dangerColor: Color {
        theme.dark
            ? Color(.sRGB, red: 1.0, green: 0.48, blue: 0.48)
            : Color(.sRGB, red: 0.68, green: 0.08, blue: 0.08)
    }

    private var okColor: Color {
        theme.dark
            ? Color(.sRGB, red: 0.42, green: 0.90, blue: 0.56)
            : Color(.sRGB, red: 0.05, green: 0.45, blue: 0.16)
    }

    private var endpoints: [ProxyEndpoint] { controller.configuration.endpoints }
    private var localInterceptID: UUID? { controller.configuration.localInterceptEndpointID }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space) {
            if endpoints.isEmpty {
                Text("Add an HTTP, HTTPS, or SOCKS5 proxy server to assign to spaces or rules.")
                    .foregroundStyle(theme.muted)
            } else {
                ForEach(endpoints) { endpoint in
                    Divider()
                    HStack(alignment: .center, spacing: Theme.gap) {
                        VStack(alignment: .leading, spacing: Theme.compact) {
                            HStack(spacing: Theme.gap) {
                                Text(verbatim: endpoint.name).fontWeight(.semibold)
                                Text(verbatim: endpoint.scheme.label)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, Theme.status)
                                    .padding(.vertical, Theme.hair)
                                    .background(theme.field, in: Capsule())
                                if endpoint.credentialID != nil {
                                    Label("Authenticated", systemImage: "key.fill")
                                        .labelStyle(.iconOnly)
                                        .font(.caption)
                                        .foregroundStyle(theme.muted)
                                        .help("Credentials stored in Keychain")
                                }
                            }
                            Text(verbatim: endpoint.displayAddress)
                                .font(Theme.host)
                                .foregroundStyle(theme.muted)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: Theme.gap)
                        probeBadge(for: controller.probeStates[endpoint.id] ?? .idle)
                            .animation(
                                still ? nil : .smooth(duration: Theme.fade), value: controller.probeStates[endpoint.id])
                        Button("Test") {
                            Task { await controller.probeEndpoint(endpoint.id) }
                        }
                        .disabled(controller.probeStates[endpoint.id] == .checking || controller.busy)
                        .accessibilityHint(Text(verbatim: endpoint.name))
                        Button("Remove", role: .destructive) {
                            Task { await controller.removeEndpoint(endpoint.id) }
                        }
                        .disabled(controller.busy || controller.lockedOut)
                        .accessibilityHint(Text(verbatim: endpoint.name))
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: Theme.gap) {
                HStack(spacing: Theme.gap) {
                    TextField("Name (e.g. Work Proxy)", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($editingServer)
                        .accessibilityLabel("Proxy server name")
                        .accessibilityIdentifier("proxyServerName")
                    ChoiceMenu(selected: ProxyScheme.allCases.firstIndex(of: scheme) ?? 0) {
                        ForEach(ProxyScheme.allCases, id: \.self) { kind in
                            Button {
                                scheme = kind
                            } label: {
                                Text(verbatim: kind.label)
                            }
                        }
                    } label: {
                        Text(verbatim: scheme.label)
                    }
                    .frame(width: 96)
                    .accessibilityLabel("Proxy protocol")
                }
                HStack(spacing: Theme.gap) {
                    TextField("Host:port (e.g. 127.0.0.1:9090)", text: $address)
                        .textFieldStyle(.roundedBorder)
                        .focused($editingServer)
                        .accessibilityLabel("Proxy server address")
                        .accessibilityIdentifier("proxyServerAddress")
                        .onSubmit { addServer() }
                    Button("Add server") { addServer() }
                        .prominent()
                        .disabled(
                            controller.busy || controller.lockedOut
                                || address.trimmingCharacters(in: .whitespaces).isEmpty
                        )
                        .accessibilityIdentifier("addProxyServer")
                }
                DisclosureGroup("Authentication (Keychain)", isExpanded: $showCredentials) {
                    HStack(spacing: Theme.gap) {
                        TextField("Username", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .focused($editingServer)
                        SecureField("Password", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .focused($editingServer)
                    }
                    .padding(.top, Theme.compact)
                }
                .font(.callout)
                if formError {
                    Text("Enter a valid host and port such as 127.0.0.1:9090 or proxy.example:8080.")
                        .font(.callout)
                        .foregroundStyle(dangerColor)
                }
            }
            if !endpoints.isEmpty {
                Divider()
                HStack(spacing: Theme.gap) {
                    VStack(alignment: .leading, spacing: Theme.compact) {
                        Text("Local intercept for non-forced traffic")
                            .fontWeight(.medium)
                        Text("Optional debugging proxy (direct when closed). Forced rules never use it.")
                            .font(.callout)
                            .foregroundStyle(theme.muted)
                    }
                    Spacer()
                    ChoiceMenu(selected: localInterceptIndex) {
                        Button("None (Direct)") {
                            Task { await controller.setLocalInterceptEndpoint(nil) }
                        }
                        ForEach(endpoints) { endpoint in
                            Button {
                                Task { await controller.setLocalInterceptEndpoint(endpoint.id) }
                            } label: {
                                Text(verbatim: "\(endpoint.name) (\(endpoint.displayAddress))")
                            }
                        }
                    } label: {
                        Text(verbatim: localInterceptTitle)
                    }
                    .disabled(controller.busy || controller.lockedOut)
                    .accessibilityLabel("Local intercept proxy")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.inset)
    }

    private var localInterceptIndex: Int {
        guard let id = localInterceptID, let idx = endpoints.firstIndex(where: { $0.id == id }) else { return 0 }
        return idx + 1
    }

    private var localInterceptTitle: String {
        if let id = localInterceptID, let endpoint = controller.configuration.endpoint(id: id) {
            return endpoint.name
        }
        return String(localized: "None (Direct)")
    }

    @ViewBuilder private func probeBadge(for state: ProxyProbeState) -> some View {
        switch state {
        case .idle:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
                .accessibilityLabel("Testing proxy connection")
        case .reachable(let ms):
            Label("TCP · \(ms) ms", systemImage: "checkmark.circle.fill")
                .font(.callout.monospacedDigit())
                .foregroundStyle(okColor)
        case .unreachable:
            Label("Unreachable", systemImage: "xmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(dangerColor)
        case .denied:
            Label("Allow Local Network for Plume in System Settings", systemImage: "network.slash")
                .font(.callout.weight(.medium))
                .foregroundStyle(dangerColor)
        case .blocked:
            Label("Not tested · Kill switch", systemImage: "xmark.shield.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(theme.muted)
        }
    }

    private func addServer() {
        formError = false
        guard let parsed = ProxyEndpoint.parse(address, defaultScheme: scheme) else {
            formError = true
            return
        }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? parsed.host : name
        let endpoint = ProxyEndpoint(name: label, scheme: parsed.scheme, host: parsed.host, port: parsed.port)
        let cred = username.isEmpty ? nil : ProxyCredential(username: username, password: password)
        name = ""
        address = ""
        username = ""
        password = ""
        showCredentials = false
        editingServer = false
        Task {
            let ok = await controller.addEndpoint(endpoint, credential: cred)
            if !ok { formError = true }
        }
    }
}

#if DEBUG
    #Preview("Servers") {
        let server = ProxyEndpoint(name: "Corp Proxy", scheme: .http, host: "127.0.0.1", port: 9090)
        var set = ProxyConfigurationSet()
        set.endpoints = [server]
        return GroupBox { ProxyServerSection(controller: ProxyController(initial: set)) }
            .padding()
            .frame(width: 660)
    }
    #Preview("Empty") {
        GroupBox { ProxyServerSection(controller: ProxyController()) }
            .padding()
            .frame(width: 660)
    }
#endif
