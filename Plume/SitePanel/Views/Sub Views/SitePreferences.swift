import SwiftUI

/// Manages permissions and confirmed HTTP exceptions without loading the sites.
struct SitePreferences: View {
    /// The selected subsection, including requests from the Window menu.
    @Binding var section: PrivacySection
    /// The global and private defaults shared by all windows.
    let privateHardening: Hardening
    /// The active ordinary registry’s choice, if available.
    let spaceHardening: HardeningChoice?
    /// The ordinary space’s device choices.
    let model: SitePanelModel
    /// The same list that site controls and the HTTP warning consult.
    let exceptions: HTTPExceptions
    /// The active space’s playback exceptions.
    let rules: ScriptPolicy?
    #if !PLUME_STORE
        /// Shared proxy controller for per-space and global kill-switch rules.
        let proxy: ProxyController
    #endif
    /// The ordinary profile identifier whose choices are shown.
    let spaceID: UUID
    #if !PLUME_STORE
        /// The active space’s default engine, absent where only WebKit is offered.
        var engines: EngineChoice? = nil
    #endif
    /// The active space’s saved logins.
    var logins: LoginVault? = nil
    /// The active space’s choices about work sign-in.
    var work: WorkSignIns? = nil
    #if !PLUME_STORE
        /// The active space’s page colors.
        var colors: SiteColors? = nil
        /// Applies an explicit selection to this space and its foreground page.
        let selectEngine: (EngineKind) -> Void
    #endif
    /// The ordinary profile that owns these permissions.
    let spaceName: String
    /// File and project decisions in this space.
    var htmlPermissions: HTMLPermissions? = nil
    @Environment(\.plumeTheme) private var theme
    @State private var input = ""
    @State private var pending: String?
    @State private var invalid = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: Theme.space) {
            HStack(spacing: Theme.space) {
                Picker("Privacy", selection: $section) {
                    Text("Browser").tag(PrivacySection.browser)
                    Text("Sites").tag(PrivacySection.sites)
                    #if !PLUME_STORE
                        Text("Proxy").tag(PrivacySection.proxy)
                    #endif
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                SettingsSpace(name: spaceName)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, Theme.indent)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    switch section {
                    case .browser:
                        if #available(macOS 26.4, *) {
                            GroupBox {
                                HardeningSettings(preferences: privateHardening, space: spaceHardening, name: spaceName)
                                    .padding(Theme.inset)
                            }
                        }
                        #if !PLUME_STORE
                            if let engines {
                                GroupBox {
                                    EngineSettings(choice: engines, select: selectEngine, spaceName: spaceName)
                                        .padding(Theme.inset)
                                }
                                if engines.available {
                                    GroupBox { EngineRules(choice: engines).padding(Theme.inset) }
                                    GroupBox { SecurityListSettings(proxy: proxy).padding(Theme.inset) }
                                    GroupBox { SecureDNSSettings(proxy: proxy).padding(Theme.inset) }
                                }
                            }
                            if #available(macOS 27.3, *), let colors, colors.supported {
                                GroupBox { PageColorSettings(colors: colors).padding(Theme.inset) }
                            }
                        #endif
                        if let logins {
                            GroupBox { SavedLogins(vault: logins).padding(Theme.inset) }
                        }
                        if let work {
                            GroupBox { WorkSites(saved: work).padding(Theme.inset) }
                        }
                    case .sites:
                        sites
                    #if !PLUME_STORE
                        case .proxy:
                            ProxyPreferences(controller: proxy, spaceID: spaceID, spaceName: spaceName)
                    #endif
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.bottom, Theme.indent)
            }
            .id(section)
        }
        .onChange(of: section) {
            editing = false
            input = ""
            invalid = false
            pending = nil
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
        .task(id: section) {
            guard section == .sites else { return }
            await rules?.prepare()
            await rules?.downloads.prepare()
            await htmlPermissions?.load()
        }
    }

    @ViewBuilder private var sites: some View {
        Text("Use the lock beside an address to manage that site’s permissions and data.")
            .foregroundStyle(theme.muted)
        GroupBox {
            VStack(alignment: .leading, spacing: Theme.gap) {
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
                    Text(
                        "Enter one device on your own network, with an optional port. Leave out paths, passwords and query strings."
                    )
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
        GroupBox { LocationAccess(model: model).padding(Theme.inset) }
        if let rules, !rules.downloads.isEmpty {
            GroupBox { TrustedDownloads(trust: rules.downloads).padding(Theme.inset) }
        }
        #if PLUME_STORE
            filePermissions
        #else
            if htmlPermissions?.entries.isEmpty == true, rules?.autoplay.isEmpty == true {
                HStack(alignment: .top, spacing: Theme.space) {
                    filePermissions
                    autoplay
                }
            } else {
                filePermissions
                autoplay
            }
        #endif
    }

    /// The files and projects whose choices were remembered, each with a way to take them back.
    @ViewBuilder private var filePermissions: some View {
        if let htmlPermissions {
            GroupBox {
                VStack(alignment: .leading, spacing: Theme.gap) {
                    Label("File permissions", systemImage: "doc.badge.gearshape").font(Theme.questionTitle)
                    if let trouble = htmlPermissions.trouble {
                        switch trouble {
                        case .unread:
                            Text("Saved permissions unavailable. Local files open restricted.")
                            Button("Try again") { Task { await htmlPermissions.load() } }
                        case .unsaved: Text("Couldn’t save the last choice. That file opens restricted.")
                        case .unremoved:
                            Text("Couldn’t remove a permission from storage. Plume no longer uses it. Try again.")
                        }
                    } else if htmlPermissions.entries.isEmpty {
                        Text("No remembered files or projects in this space.")
                    }
                    ForEach(htmlPermissions.entries) { grant in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(verbatim: grant.path).textSelection(.enabled)
                                Text(grant.project ? "Project and subfolders" : "One file")
                                if htmlPermissions.isRefused(grant) { Text("No longer used").bold() }
                                if grant.rights.scripts { Text("JavaScript") }
                                if grant.rights.network { Text("Internet access") }
                                if grant.rights.assets { Text("Related files") }
                            }
                            Spacer()
                            Button("Remove") {
                                Task { await htmlPermissions.change(grant, remove: true) }
                            }.disabled(htmlPermissions.saving)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.inset)
            }
        }
    }

    #if !PLUME_STORE
        @ViewBuilder private var autoplay: some View {
            if let rules, rules.ready {
                GroupBox {
                    VStack(alignment: .leading, spacing: Theme.gap) {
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
    #endif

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
