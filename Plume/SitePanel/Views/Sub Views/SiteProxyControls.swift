import SwiftUI

/// Per-site proxy routing status and quick override inside the Site Information popover.
struct SiteProxyControls: View {
    /// Current live page supplying committed location and settings handoff.
    let page: PageNavigation
    /// Shared proxy controller enforcing rules for this space.
    let controller: ProxyController
    /// Verified site authority (`host` or `host:port`).
    let site: String
    /// Owning ordinary space identifier, absent for private windows.
    let spaceID: UUID?
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still

    // The page’s own address also matches rules that name a path.
    private var decision: ProxyDecision {
        guard case .web(let address, _) = page.location, address.authority == site else {
            return controller.decision(forAuthority: site, spaceID: spaceID)
        }
        return controller.decision(for: address.url, spaceID: spaceID)
    }

    private var endpoints: [ProxyEndpoint] { controller.configuration.endpoints }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            HStack(alignment: .center, spacing: Theme.gap) {
                Label(statusTitle, systemImage: statusSymbol)
                    .font(Theme.body.weight(.semibold))
                    .foregroundStyle(statusColor)
                Spacer(minLength: Theme.gap)
                if let openSettings = page.openProxySettings {
                    Button("Proxy settings…") {
                        page.showingScripts = false
                        openSettings()
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("openProxySettings")
                }
            }
            Text(verbatim: statusDetail)
                .font(.callout.weight(.medium))
                .foregroundStyle(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if controller.lockedOut || controller.configuration.isActive(for: spaceID) {
                if controller.configuration.permits(.calls, in: spaceID) && !controller.lockedOut {
                    Label("Calls are paused because Plume can’t verify the WebRTC route.", systemImage: "phone.down")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Calls are paused by your proxy settings.", systemImage: "phone.down")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let spaceID, !controller.lockedOut, !controller.configuration.manualKillSwitch {
                HStack(spacing: Theme.gap) {
                    Text("This site")
                        .font(Theme.body.weight(.medium))
                    Spacer()
                    ChoiceMenu(selected: currentChoiceIndex) {
                        Button("Follow space rules") {
                            applySiteOverride(nil, in: spaceID)
                        }
                        ForEach(endpoints) { endpoint in
                            Button {
                                applySiteOverride(.proxy(endpoint.id), in: spaceID)
                            } label: {
                                Text("Force via \(endpoint.name)")
                            }
                        }
                        Button("Block locally") {
                            applySiteOverride(.block, in: spaceID)
                        }
                        Button("Direct (no proxy)") {
                            applySiteOverride(.direct, in: spaceID)
                        }
                    } label: {
                        Text(verbatim: currentChoiceTitle)
                    }
                    .controlSize(.small)
                    .disabled(controller.busy)
                    .accessibilityLabel("Proxy override for \(site)")
                    .accessibilityIdentifier("siteProxyChoice")
                }
            }
            if let pages = controller.interruption {
                ProxyReloadQuestion(pages: pages, answer: controller.answerInterruption)
                    .transition(.opacity)
            }
        }
        .onAppear { controller.canAsk(true) }
        .onDisappear { controller.canAsk(false) }
        .animation(still ? nil : .smooth(duration: Theme.fade), value: controller.interruption)
        .animation(still ? nil : .smooth(duration: Theme.fade), value: decision)
    }

    private var statusSymbol: String {
        switch decision {
        case .proxy: "network.badge.shield.half.filled"
        case .blocked: "shield.slash.fill"
        case .localIntercept: "arrow.triangle.branch"
        case .direct: "network"
        }
    }

    private var statusTitle: LocalizedStringResource {
        switch decision {
        case .proxy: "Proxied · Kill switch armed"
        case .blocked: "Blocked by Proxy Kill Switch"
        case .localIntercept: "Local intercept proxy"
        case .direct: "Direct connection"
        }
    }

    private var statusColor: Color {
        switch decision {
        case .proxy: theme.accent
        case .blocked:
            theme.dark
                ? Color(.sRGB, red: 1.0, green: 0.48, blue: 0.48)
                : Color(.sRGB, red: 0.68, green: 0.08, blue: 0.08)
        case .localIntercept, .direct: theme.ink
        }
    }

    private var statusDetail: String {
        switch decision {
        case .proxy(let endpoint, let source):
            let via = "\(endpoint.name) (\(endpoint.displayAddress))"
            switch source {
            case .globalRule(let pattern):
                return String(localized: "Via \(via) · Global rule \(pattern).")
            case .spaceRule(let pattern):
                return String(localized: "Via \(via) · Space rule \(pattern).")
            case .spaceAllTraffic:
                return String(localized: "Via \(via) · Space all-traffic proxy.")
            }
        case .blocked(let reason):
            switch reason {
            case .manualKillSwitch:
                return String(localized: "The kill switch is on. Plume blocks external browsing requests.")
            case .routeChanged:
                return String(localized: "Routing changed. Reload to use the new protection.")
            case .storageUnavailable:
                return String(localized: "Proxy rules failed verification. Traffic fails closed.")
            case .missingEndpoint(let label):
                return String(localized: "Missing proxy server for \(label). Traffic fails closed.")
            case .explicitBlockRule(let pattern):
                return String(localized: "Blocked locally by rule \(pattern).")
            case .proxyUnreachable(let address):
                return String(localized: "Required proxy \(address) is unreachable. Check the server and try again.")
            }
        case .localIntercept(let endpoint):
            return String(localized: "Non-forced traffic routed via \(endpoint.name) when available.")
        case .direct:
            return String(localized: "No proxy rule matches this site.")
        }
    }

    private var existingSiteRule: ProxyRule? {
        guard let spaceID, let parsed = ProxyPatternParser.parseSingle(siteHost) else { return nil }
        return controller.configuration.spaceConfig(for: spaceID).rules.first {
            $0.enabled && $0.pattern == parsed.pattern
        }
    }

    private var siteHost: String {
        if site.hasPrefix("["), let close = site.firstIndex(of: "]") {
            return String(site[site.index(after: site.startIndex)..<close])
        }
        if let colon = site.lastIndex(of: ":"), site.firstIndex(of: ":") == colon {
            return String(site[..<colon])
        }
        return site
    }

    /// The row of the choice in effect, or nil when its server is gone.
    ///
    /// The title then says that it blocks.
    private var currentChoiceIndex: Int? {
        guard let rule = existingSiteRule else { return 0 }
        switch rule.action {
        case .proxy(let id):
            return endpoints.firstIndex { $0.id == id }.map { $0 + 1 }
        case .block:
            return endpoints.count + 1
        case .direct:
            return endpoints.count + 2
        }
    }

    private var currentChoiceTitle: String {
        guard let rule = existingSiteRule else { return String(localized: "Follow space rules") }
        switch rule.action {
        case .proxy(let id):
            if let endpoint = controller.configuration.endpoint(id: id) {
                return String(localized: "Force via \(endpoint.name)")
            }
            return String(localized: "Missing server (Blocked)")
        case .block:
            return String(localized: "Block locally")
        case .direct:
            return String(localized: "Direct (no proxy)")
        }
    }

    private func applySiteOverride(_ action: ProxyRuleAction?, in spaceID: UUID) {
        Task {
            guard page.scriptSite == site, page.showingScripts, page.proxyController === controller,
                page.proxySpaceID == spaceID
            else { return }
            await controller.setSiteOverride(authority: site, action: action, in: spaceID)
        }
    }
}

#if DEBUG
    #Preview("Proxied site") {
        let server = ProxyEndpoint(name: "Corp Proxy", scheme: .http, host: "127.0.0.1", port: 9090)
        var set = ProxyConfigurationSet()
        set.endpoints = [server]
        if let rule = ProxyRule(rawPattern: "corp.example", action: .proxy(server.id)) {
            set.globalRules = [rule]
        }
        let page = PageNavigation()
        page.openProxySettings = {}
        return SiteProxyControls(
            page: page, controller: ProxyController(initial: set), site: "corp.example", spaceID: UUID()
        )
        .padding()
        .frame(width: 420)
    }
#endif
