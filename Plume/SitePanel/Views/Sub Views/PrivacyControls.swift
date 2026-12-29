import SwiftUI

/// Separates the current site's storage from the entire space before a destructive action.
struct PrivacyControls: View {
    /// The visible page that opened this panel.
    let page: PageNavigation
    /// The website data boundary owned by that page.
    let store: WebKitStorage
    /// The normalized source authority for link cleaning.
    let site: String
    /// Whether all data is scoped to a private window.
    let privateWindow: Bool
    /// The space’s device choices.
    let permissions: SitePanelModel?
    @State private var expanded = false
    @State private var group: WebsiteRemoval?
    @State private var scope: Scope?
    @State private var clearing = false
    @State private var result: Bool?
    @State private var lookup = true
    @State private var clearedCookies: Bool?
    private enum Scope {
        case site, space, forget
        #if !PLUME_STORE
            case chromium
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Divider()
            #if !PLUME_STORE
                if #available(macOS 27.3, *), store.colors.supported {
                    SiteColorControls(page: page, colors: store.colors, site: site)
                    Divider()
                }
            #endif
            DisclosureGroup(isExpanded: $expanded) {
                details.padding(.top, Theme.gap)
                    #if os(iOS)
                        // The group cuts off what leaves its edge, and a switch is drawn slightly wider than its place.
                        .padding(.trailing, Theme.hair)
                    #endif
            } label: {
                Text("Privacy and security")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { expanded.toggle() }
            }
            .disabled(clearing)
            .onChange(of: expanded) {
                if !expanded {
                    scope = nil
                    group = nil
                    lookup = true
                }
            }
            if !expanded {
                let rules = store.protection.rules(site)
                #if PLUME_STORE
                    let weaker = !store.links.cleans(site)
                #else
                    let weaker =
                        page.fingerprintUnavailable || !rules.extraTracking || !rules.fingerprinting
                        || !store.links.cleans(site)
                #endif
                if weaker {
                    Label("Some protections are off", systemImage: "exclamationmark.shield")
                        .font(Theme.note.weight(.medium))
                }
                if page.activeProtection != rules {
                    Text("Reload to apply changes. These choices last for this session.").font(Theme.note.bold())
                }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            ProtectionControls(page: page, policy: store.protection, site: site)
            if !privateWindow, let list = page.httpExceptions {
                if !list.sites.isEmpty {
                    DisclosureGroup("HTTP exceptions") {
                        ForEach(list.sites.sorted(), id: \.self) { authority in
                            HStack {
                                Text(verbatim: authority).fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Button("Remove") {
                                    Task { await list.change(authority, allow: false) }
                                }
                                .disabled(list.busy || clearing)
                            }
                        }
                    }
                }
                if list.failed {
                    Text("Couldn’t update HTTP exceptions. No exceptions will be used until this is resolved.")
                }
            }
            if #available(macOS 27, *) {
                HStack {
                    Text("Clean tracking links")
                    Spacer()
                    Toggle(
                        "Clean tracking links",
                        isOn: Binding(
                            get: { store.links.cleans(site) },
                            set: { enabled in
                                if current, enabled != store.links.cleans(site) { store.links.toggle(site) }
                            })
                    )
                    .labelsHidden().toggleStyle(.switch).controlSize(Theme.panelControl)
                    .accessibilityIdentifier("cleanLinks")
                }
                Text("This site, this session. Global Privacy Control stays on.")
                    .font(Theme.note.weight(.medium))
            }
            Divider()
            if let group {
                HStack {
                    if group.cookies { Label("Cookies", systemImage: "tray") }
                    if group.otherStorage { Label("Site storage", systemImage: "externaldrive") }
                }
            } else if !lookup {
                #if PLUME_STORE
                    Text("No data found for this site.").font(Theme.note.weight(.medium))
                #else
                    Text("No WebKit data found for this site.").font(Theme.note.weight(.medium))
                #endif
            }
            if clearing {
                ProgressView("Clearing data…").controlSize(Theme.panelControl)
            } else if let scope {
                #if PLUME_STORE
                    explanation(scope)
                #else
                    if scope == .chromium {
                        Text(verbatim: site).bold()
                        Text(
                            "Clear this website’s cookies and storage in Chromium? Sites that share its sign-in are signed out too."
                        )
                    } else if scope == .forget {
                        if let group { Text(verbatim: group.domain).bold() }
                        if page.engine == .chromium {
                            Text("Remove this site’s data in both engines, its visits, permissions and other choices?")
                        } else {
                            Text(
                                "Remove this site’s WebKit data, visits, permissions and other choices? Chromium data stays."
                            )
                        }
                        Text("Tabs, files, bookmarks, saved logins and blocked scripts stay.").font(Theme.note)
                    } else if scope == .site, let group {
                        Text(verbatim: group.domain).bold()
                        Text("Remove WebKit cookies and storage for this group of sites? Extension settings stay.")
                    } else if privateWindow {
                        Text("Clear WebKit data in this private window? Close the window to end its Chromium session.")
                    } else {
                        Text(
                            "Clear WebKit data, extension access and HTTP exceptions in this space? Chromium storage stays."
                        )
                    }
                #endif
                if scope != .forget {
                    Text("Open tabs can save new data. History and saved files stay.").font(Theme.note)
                }
                HStack {
                    Button("Cancel") { self.scope = nil }
                    Button("Clear data", role: .destructive) { if current { clearing = true } }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { choices }
                    VStack(alignment: .leading) { choices }
                }
                #if !PLUME_STORE
                    if let clearedCookies {
                        if clearedCookies {
                            Text(
                                "Chromium cleared this site. Cached files stay until you reset saved Chromium data in Privacy."
                            )
                        } else {
                            Text("Chromium could not confirm removal.")
                        }
                    }
                #endif
                if clearedCookies == nil, let result {
                    if result {
                        Label("Data cleared", systemImage: "checkmark.circle")
                    } else {
                        Text("Some data may remain. Close other tabs and try again.")
                    }
                }
            }
        }
        .task(id: expanded) {
            guard expanded, current else { return }
            lookup = true
            if !privateWindow { await page.httpExceptions?.prepare() }
            await refresh()
        }
        .task(id: clearing) {
            guard clearing, current, let scope else { return }
            do {
                result = nil
                clearedCookies = nil
                switch scope {
                #if !PLUME_STORE
                    case .chromium:
                        guard case .web(let address, _) = page.location else { throw WebKitStorage.Failure.incomplete }
                        clearedCookies = await page.clearChromiumSite?(address) ?? false
                #endif
                case .forget:
                    guard let permissions, let forget = page.forgetVisits, page.secureSite == site,
                        case .web(let address, _) = page.location, let host = address.url.host()
                    else { throw WebKitStorage.Failure.incomplete }
                    page.panels.permit(nil)
                    if let rules = page.scripts {
                        await rules.flush()
                        rules.setAutoplay(site, allow: false)
                        await rules.flush()
                        await rules.downloads.prepare()
                        rules.downloads.set(site, allow: false)
                        await rules.downloads.flush()
                        guard rules.downloads.ready, rules.downloads.failedSite != site else {
                            throw WebKitStorage.Failure.incomplete
                        }
                        guard rules.playbackFailure != site else { throw WebKitStorage.Failure.incomplete }
                    }
                    permissions.reset(site)
                    page.changeZoom?(0)
                    let forgotten = store.forgetChoices(for: site)
                    let secured = await page.httpExceptions?.forget(host: host) ?? true
                    await permissions.flushLocation()
                    try await forget(site)
                    if !site.contains(":") { try await forget(site + ":443") }
                    if let group { try await group.remove() }
                    #if PLUME_STORE
                        let emptied = true
                    #else
                        let emptied =
                            page.engine == .webKit ? true : await page.clearChromiumSite?(address) ?? false
                    #endif
                    guard forgotten, secured, emptied, !permissions.locationError else {
                        throw WebKitStorage.Failure.incomplete
                    }
                case .site:
                    guard let group else { throw WebKitStorage.Failure.incomplete }
                    try await group.remove()
                case .space:
                    if let list = page.httpExceptions, !(await list.change(nil, allow: false)) {
                        throw WebKitStorage.Failure.incomplete
                    }
                    try await store.clearBrowsingData()
                }
                if clearedCookies == nil { result = true }
            } catch {
                result = false
            }
            self.scope = nil
            if current { await refresh() }
            clearing = false
        }
    }

    @ViewBuilder private var choices: some View {
        if !privateWindow, page.forgetVisits != nil, page.secureSite == site {
            Button("Forget site…") { if current { scope = .forget } }
                .disabled(lookup)
        }
        #if !PLUME_STORE
            if page.engine == .chromium {
                Button("Clear Chromium site data…") { if current { scope = .chromium } }
            }
        #endif
        Button {
            if current, group != nil { scope = .site }
        } label: {
            #if PLUME_STORE
                Text("Clear site data…")
            #else
                Text("Clear WebKit site data…")
            #endif
        }
        .disabled(lookup || group == nil)
        Button {
            if current { scope = .space }
        } label: {
            #if PLUME_STORE
                if privateWindow { Text("Clear private data…") } else { Text("Clear space data…") }
            #else
                if privateWindow { Text("Clear private WebKit data…") } else { Text("Clear WebKit space data…") }
            #endif
        }
    }

    #if PLUME_STORE
        /// Says what an action removes and what stays, before the person confirms it.
        @ViewBuilder private func explanation(_ scope: Scope) -> some View {
            switch scope {
            case .forget:
                if let group { Text(verbatim: group.domain).bold() }
                Text("Remove this site’s data, visits, permissions and other choices?")
                Text("Tabs, files, bookmarks, saved logins and blocked scripts stay.").font(Theme.note)
            case .site:
                if let group { Text(verbatim: group.domain).bold() }
                Text("Remove cookies and storage for this group of sites?")
            case .space:
                if privateWindow {
                    Text("Clear the data of your private tabs?")
                } else {
                    Text("Clear website data and HTTP exceptions in this space?")
                }
            }
        }
    #endif

    private var current: Bool {
        page.privacyStore === store && page.scriptSite == site && page.showingScripts
    }

    private func refresh() async {
        guard current, case .web(let address, _) = page.location else { return }
        lookup = true
        let records = await store.removal(for: address)
        guard !Task.isCancelled, current else { return }
        group = records
        lookup = false
    }
}
