import SwiftUI

/// Distinguishes the loaded document from the saved choice for the next visit.
struct ScriptControls: View {
    /// The document that owns the disclosure.
    let page: PageNavigation
    /// The space that owns the decision.
    let rules: ScriptPolicy
    /// The normalized authority shown to the user.
    let site: String

    /// Whether a change is limited to this window.
    var privateWindow = false
    /// The ordinary space’s device choices.
    var permissions: SitePanelModel?
    @Environment(\.plumeTheme) private var theme
    #if os(macOS) && PLUME_UNIVERSAL_LINKS
        @State private var siteApp = SiteAppModel()
    #endif

    var body: some View {
        let allowed = rules.allows(site)
        let temporary = rules.unsavedBlocks.contains(site)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space) {
                SiteSummary(page: page, site: site, permissions: permissions)
                #if os(macOS) && PLUME_UNIVERSAL_LINKS
                    if let app = siteApp.app {
                        OpenInApp(
                            name: app.name, summary: app.summary, opening: siteApp.opening, failed: siteApp.failed
                        ) {
                            Task { await siteApp.open(page) }
                        }
                        Divider()
                    }
                #endif
                if page.scriptSite == site {
                    #if !PLUME_STORE
                        if let proxy = page.proxyController {
                            SiteProxyControls(
                                page: page, controller: proxy, site: site,
                                spaceID: privateWindow ? nil : page.proxySpaceID
                            )
                            Divider()
                        }
                    #endif
                    if rules.ready && page.secureSite == site {
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            #if !PLUME_STORE
                                Toggle(
                                    "Allow autoplay",
                                    isOn: Binding(
                                        get: { rules.allowsAutoplay(site) },
                                        set: { allow in
                                            guard page.secureSite == site, page.scriptSite == site,
                                                page.showingScripts
                                            else { return }
                                            rules.setAutoplay(site, allow: allow)
                                        })
                                )
                                .accessibilityIdentifier("site-autoplay")
                                .disabled(rules.saving)
                                if rules.playbackFailure == site {
                                    Text("Couldn’t save autoplay. Check this setting before quitting.")
                                } else if rules.allowsAutoplay(site) && page.autoplayUnavailable {
                                    Text("Autoplay is unavailable on this Mac.")
                                } else if rules.allowsAutoplay(site) != page.runningAutoplay {
                                    Text("Reload to apply autoplay changes.")
                                }
                            #endif
                            Toggle(
                                "Allow pop-ups in this tab",
                                isOn: Binding(
                                    get: { page.panels.permittedSite == site },
                                    set: { allow in
                                        guard page.secureSite == site, page.scriptSite == site,
                                            page.showingScripts
                                        else { return }
                                        page.panels.permit(allow ? site : nil)
                                    })
                            )
                            .accessibilityIdentifier("site-popups")
                            DownloadTrustToggle(page: page, trust: rules.downloads, site: site)
                        }
                        .toggleStyle(.switch)
                        .controlSize(Theme.panelControl)
                        .font(Theme.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if temporary && !rules.full && rules.ready {
                        Text("Couldn’t save. This block lasts until you quit.")
                            .fontWeight(.semibold)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .center, spacing: Theme.gap) {
                        VStack(alignment: .leading, spacing: Theme.compact) {
                            if !rules.ready {
                                Text("JavaScript is off. Site settings couldn’t load.")
                            } else if temporary && rules.full {
                                Text(
                                    "Site list full. This block lasts until you quit. Remove a saved block to make room."
                                )
                            } else if !temporary && rules.failedSite == site {
                                Text("Couldn’t save this change. Try again.")
                            }
                            if rules.ready && allowed != page.runningScripts {
                                if allowed {
                                    Text("Reload to allow JavaScript. It’s still off on this page.")
                                } else {
                                    Text("Reload to block JavaScript. It’s still on for this page.")
                                }
                            } else if rules.ready && allowed {
                                if privateWindow {
                                    Text("JavaScript is allowed in this private window.")
                                } else {
                                    Text("JavaScript is allowed in this space.")
                                }
                            } else if rules.ready {
                                if privateWindow {
                                    Text("JavaScript is blocked in this private window.")
                                } else {
                                    Text("JavaScript is blocked in this space.")
                                }
                            }
                        }
                        .font(Theme.body.weight(.medium))
                        .foregroundStyle(theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        HStack(spacing: Theme.gap) {
                            if temporary && !rules.full {
                                Button("Retry Save") {
                                    guard page.scriptSite == site, page.showingScripts else { return }
                                    rules.set(site, allow: false)
                                }
                                .disabled(rules.saving)
                            }
                            if rules.ready {
                                Button {
                                    guard page.scriptSite == site, page.showingScripts else { return }
                                    if allowed { page.endAlerts() }
                                    rules.set(site, allow: !allowed)
                                } label: {
                                    if allowed { Text("Block JavaScript") } else { Text("Allow JavaScript") }
                                }
                                .keyboardShortcut("j", modifiers: [.command, .shift])
                                .disabled(rules.saving)
                            }
                        }
                        .controlSize(Theme.panelControl)
                    }
                    if let store = page.privacyStore {
                        PrivacyControls(
                            page: page, store: store, site: site, privateWindow: privateWindow, permissions: permissions
                        )
                        .id(site)
                    }
                }
            }
            .font(Theme.body)
            .foregroundStyle(theme.ink)
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .padding(Theme.group)
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(macOS) && PLUME_UNIVERSAL_LINKS
            .task(id: SiteAppModel.address(of: page)?.url) { await siteApp.look(for: SiteAppModel.address(of: page)) }
        #endif
        #if os(macOS)
            .frame(width: Theme.message + Theme.header)
            .frame(maxHeight: Theme.siteDetailsHeight)
        #endif
        .fixedSize(horizontal: false, vertical: true)
        #if os(macOS)
            // Keep the origin and device controls legible over both bright and dark pages.
            .background(theme.surface)
            .background(PresentationLabel(name: String(localized: "Site information")))
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Site information")
        .accessibilityAddTraits(.isModal)
        .id(site)
        .id(page.searchIdentity)
    }
}

#if DEBUG
    extension ScriptControls {
        /// Creates a simulated site with no website or storage access.
        ///
        /// - Parameters:
        ///   - site: The authority for the preview.
        ///   - available: Whether the settings loaded.
        ///   - failed: Whether the last write failed.
        /// - Returns: The native controls with in-memory settings.
        static func preview(site: String = "birds.example", available: Bool = true, failed: Bool = false) -> Self {
            let page = PageNavigation()
            let rules = ScriptPolicy.preview(available: available, failure: failed ? site : nil)
            page.scripts = rules
            page.runningScripts = available
            page.showingScripts = true
            if let url = URL(string: "https://" + site), let address = WebAddress(url) {
                page.location = .web(address, secure: true)
            }
            return Self(page: page, rules: rules, site: site)
        }
    }

    #Preview("No blocked sites") { ScriptControls.preview() }
    #Preview("Long site") { ScriptControls.preview(site: String(repeating: "notes.", count: 38) + "birds.example") }
    #Preview("Unavailable") { ScriptControls.preview(available: false) }
    #Preview("Save failed") { ScriptControls.preview(failed: true) }
#endif
