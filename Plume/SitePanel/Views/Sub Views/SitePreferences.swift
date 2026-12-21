import SwiftUI

/// Manages permissions and confirmed HTTP exceptions without loading the sites.
struct SitePreferences: View {
    /// The ordinary space’s device choices.
    let model: SitePanelModel
    /// The same list that site controls and the HTTP warning consult.
    let exceptions: HTTPExceptions
    /// The active space’s playback exceptions.
    let rules: ScriptPolicy?
    /// Shared proxy controller for per-space and global kill-switch rules.
    let proxy: ProxyController
    /// The ordinary profile identifier owning space-scoped proxy rules.
    let spaceID: UUID
    /// The active space’s default engine, absent where only WebKit is offered.
    var engines: EngineChoice? = nil
    /// Applies an explicit selection to this space and its foreground page.
    let selectEngine: (EngineKind) -> Void
    /// The ordinary profile that owns these permissions.
    let spaceName: String
    @Environment(\.plumeTheme) private var theme
    @State private var input = ""
    @State private var pending: String?
    @State private var invalid = false
    @FocusState private var editing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.indent) {
                HStack {
                    Label("Privacy", systemImage: "hand.raised").font(Theme.heading)
                    Spacer()
                    SettingsSpace(name: spaceName)
                }
                Text("Use the lock beside an address to manage that site’s permissions and data.")
                    .foregroundStyle(theme.muted)
                if let engines {
                    GroupBox { EngineSettings(choice: engines, select: selectEngine).padding(Theme.inset) }
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: Theme.space) {
                        Label("HTTP exceptions", systemImage: "lock.open").font(Theme.questionTitle)
                        HStack {
                            TextField("Host or HTTP address", text: $input)
                                .autocorrectionDisabled()
                                .focused($editing)
                                .accessibilityLabel("Host or HTTP address")
                                .accessibilityIdentifier("httpExceptionInput")
                                .onChange(of: input) { invalid = false }
                                .onSubmit(review)
                            Button("Add HTTP Exception…", action: review)
                                .disabled(input.isEmpty)
                                .accessibilityIdentifier("addHTTPException")
                        }
                        .controlSize(.large)
                        .disabled(exceptions.busy)
                        if invalid {
                            Text("Enter one host with an optional port. Leave out paths, passwords and query strings.")
                        }
                        if exceptions.failed {
                            Text("Couldn’t update HTTP exceptions. No exceptions will be used until this is resolved.")
                        } else if exceptions.busy {
                            ProgressView().controlSize(.small)
                        } else if exceptions.sites.isEmpty {
                            Text("No HTTP exceptions in this space.").foregroundStyle(theme.muted)
                        }
                        ForEach(exceptions.sites.sorted(), id: \.self) { site in
                            Divider()
                            HStack {
                                Text(verbatim: site).font(Theme.host).textSelection(.enabled)
                                Spacer()
                                Button("Remove") {
                                    Task { await exceptions.change(site, allow: false) }
                                }
                                .disabled(exceptions.busy)
                                .accessibilityIdentifier("removeHTTPException")
                                .accessibilityHint(Text(verbatim: site))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.inset)
                }
                if #available(macOS 27, *) {
                    GroupBox { LocationAccess(model: model).padding(Theme.inset) }
                }
                ProxyPreferences(controller: proxy, spaceID: spaceID, spaceName: spaceName)
                if let rules, rules.ready {
                    GroupBox {
                        VStack(alignment: .leading, spacing: Theme.space) {
                            Label("Allow autoplay", systemImage: "play.circle").font(Theme.questionTitle)
                            if rules.autoplay.isEmpty {
                                Text("Autoplay is off for all sites.").foregroundStyle(theme.muted)
                            }
                            if rules.playbackFailure != nil {
                                Text("Couldn’t save autoplay. Check this setting before quitting.")
                            }
                            ForEach(rules.autoplay.sorted(), id: \.self) { site in
                                Divider()
                                HStack {
                                    Text(verbatim: site).font(Theme.host).textSelection(.enabled)
                                    Spacer()
                                    Button("Remove") { rules.setAutoplay(site, allow: false) }
                                        .disabled(rules.saving)
                                        .accessibilityHint(Text(verbatim: site))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.inset)
                    }
                }
            }
            .padding(Theme.margin)
        }
        .foregroundStyle(theme.ink)
        .privacySensitive()
        .task(id: spaceID) {
            input = ""
            pending = nil
            invalid = false
            await exceptions.prepare()
        }
        .confirmHTTPException($pending) { site in
            guard HTTPDestination.exception(input) == site else { return }
            let draft = input
            Task {
                if await exceptions.change(site, allow: true), input == draft { input = "" }
            }
        }
        .task { await rules?.prepare() }
    }

    private func review() {
        guard !exceptions.busy, !input.isEmpty else { return }
        guard let site = HTTPDestination.exception(input) else {
            invalid = true
            return
        }
        editing = false
        pending = site
    }
}
