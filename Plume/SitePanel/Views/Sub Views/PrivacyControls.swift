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
    private enum Scope { case site, space, forget, chromium }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gap) {
            Divider()
            if #available(macOS 27.3, *), store.colors.supported {
                SiteColorControls(page: page, colors: store.colors, site: site)
                Divider()
            }
            DisclosureGroup(isExpanded: $expanded) {
                details.padding(.top, Theme.gap)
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
                if page.fingerprintUnavailable || !rules.extraTracking || !rules.fingerprinting
                    || !store.links.cleans(site)
                {
                    Label("Some protections are off", systemImage: "exclamationmark.shield")
                        .font(.callout.weight(.medium))
                }
                if page.activeProtection != rules {
                    Text("Reload to apply changes. These choices last for this session.").font(.callout.bold())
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
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("cleanLinks")
                }
                Text("This site, this session. Global Privacy Control stays on.")
                    .font(.callout.weight(.medium))
            }
            Divider()
            if let group {
                HStack {
                    if group.cookies { Label("Cookies", systemImage: "tray") }
                    if group.otherStorage { Label("Site storage", systemImage: "externaldrive") }
                }
            } else if !lookup {
                Text("No WebKit data found for this site.").font(.callout.weight(.medium))
            }
            if clearing {
                ProgressView("Clearing data…").controlSize(.small)
            } else if let scope {
                if scope == .chromium {
                    Text(verbatim: site).bold()
                    Text("Remove Chromium host cookies? Shared domain cookies and other storage may remain.")
                } else if scope == .forget {
                    if let group { Text(verbatim: group.domain).bold() }
                    Text(
                        "Remove WebKit group data, visits to this site, device permissions and zoom? Chromium storage stays."
                    )
                    Text("Tabs, files, bookmarks and security restrictions stay.").font(.callout)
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
                if scope != .forget {
                    Text("Open tabs can save new data. History and saved files stay.").font(.callout)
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
                if let clearedCookies {
                    if clearedCookies {
                        Text(
                            "Chromium removed host cookies. Other data may remain. Reset saved Chromium data in Privacy."
                        )
                    } else {
                        Text("Chromium could not confirm removal.")
                    }
                } else if let result {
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
                case .chromium:
                    guard case .web(let address, _) = page.location else { throw WebKitStorage.Failure.incomplete }
                    clearedCookies = await page.removeChromiumCookies?(address) ?? false
                case .forget:
                    guard let permissions, let forget = page.forgetVisits, page.secureSite == site else {
                        throw WebKitStorage.Failure.incomplete
                    }
                    page.panels.permit(nil)
                    if let rules = page.scripts {
                        await rules.flush()
                        rules.setAutoplay(site, allow: false)
                        await rules.flush()
                        guard rules.playbackFailure != site else { throw WebKitStorage.Failure.incomplete }
                    }
                    permissions.reset(site)
                    page.changeZoom?(0)
                    store.colors.set(site, adapt: true)
                    if !store.links.cleans(site) { store.links.toggle(site) }
                    await permissions.flushLocation()
                    try await forget(site)
                    if !site.contains(":") { try await forget(site + ":443") }
                    if let group { try await group.remove() }
                    guard !permissions.locationError else { throw WebKitStorage.Failure.incomplete }
                case .site:
                    guard let group else { throw WebKitStorage.Failure.incomplete }
                    try await group.remove()
                case .space:
                    if let list = page.httpExceptions, !(await list.change(nil, allow: false)) {
                        throw WebKitStorage.Failure.incomplete
                    }
                    try await store.clearBrowsingData()
                }
                if scope != .chromium { result = true }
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
        if page.engine == .chromium {
            Button("Clear Chromium cookies…") { if current { scope = .chromium } }
        }
        Button("Clear WebKit site data…") { if current, group != nil { scope = .site } }
            .disabled(lookup || group == nil)
        Button {
            if current { scope = .space }
        } label: {
            if privateWindow { Text("Clear private WebKit data…") } else { Text("Clear WebKit space data…") }
        }
    }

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
