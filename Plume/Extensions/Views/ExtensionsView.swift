import SwiftUI

/// Lists the Safari extensions installed on this Mac and the rights each requests in this space.
struct ExtensionsView: View {
    /// Resolves the focused ordinary space only when its extension window is visible.
    let resolveHost: () -> ExtensionHost?
    /// Routes a verified provider to its ordinary browser window.
    var openSettings: (BrowserAddon, ExtensionHost) async -> Bool = { _, _ in false }
    #if !PLUME_STORE
        /// The installer for Chromium’s extensions, absent in a copy of Plume without that engine.
        var chrome: ChromeStore?
        /// Opens a Chrome extension’s settings in the last ordinary window.
        var openChromeSettings: (ChromeExtension) -> Bool = { _ in false }
        /// Opens the Chrome Web Store in the last ordinary window.
        var browseStore: () -> Void = {}
        /// Decides how Plume may reach the store.
        var proxy: ProxyController?
        @State private var reviewing = false
    #endif
    /// The last ordinary space that owns these grants.
    var spaceName: String?
    @Environment(\.plumeTheme) private var theme
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var visible = false

    private struct Search: Equatable {
        let host: ObjectIdentifier?
        let active: Bool
    }

    var body: some View {
        let host = visible ? resolveHost() : nil
        let addons = host == nil ? samples : host?.installed
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.indent) {
                HStack {
                    Label("Extensions", systemImage: "puzzlepiece.extension")
                        .font(Theme.heading)
                    Spacer()
                    if let spaceName { SettingsSpace(name: spaceName) }
                }
                #if !PLUME_STORE
                    Text("Safari extensions work in WebKit tabs. Chrome extensions work in Chromium tabs.")
                        .foregroundStyle(theme.muted)
                #endif
                Text("From the App Store").font(Theme.title).accessibilityAddTraits(.isHeader)
                Text("Only in this space. Private windows never share these extensions.")
                    .foregroundStyle(theme.muted)
                if let addons {
                    ForEach(addons) { addon in
                        ExtensionCard(
                            addon: addon, host: host, state: state(addon, host: host), openSettings: openSettings
                        )
                        .transition(.opacity)
                    }
                    .id(host.map(ObjectIdentifier.init))
                    if host != nil, addons.isEmpty {
                        SceneMessage("No Safari extensions installed", scene: .extensions) {
                            Text(
                                "Install an app with a Safari extension in Applications. It appears here when you return."
                            )
                        }
                        .transition(.opacity)
                    }
                } else if host != nil {
                    ExtensionSearch()
                }
                if visible, host == nil {
                    Text("Extensions need an ordinary space with local storage.")
                        .font(.callout).foregroundStyle(theme.muted)
                }
                #if !PLUME_STORE
                    if let chrome { chromeList(chrome) }
                #endif
            }
            .padding(Theme.margin)
            #if !PLUME_STORE
                .animation(still ? nil : .smooth(duration: Theme.fade), value: chrome?.items)
            #endif
            .animation(still ? nil : .smooth(duration: Theme.fade), value: addons)
        }
        .frame(minWidth: Theme.message + Theme.margin, minHeight: Theme.commandHeight)
        .foregroundStyle(theme.ink)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        // Someone may install or remove an app while this window is in the background.
        .task(id: Search(host: host.map(ObjectIdentifier.init), active: active)) {
            if active || host?.installed == nil { await host?.refresh() }
        }
    }

    #if !PLUME_STORE
        @ViewBuilder private func chromeList(_ chrome: ChromeStore) -> some View {
            HStack {
                Text("From the Chrome Web Store").font(Theme.title).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Open Chrome Web Store") { browseStore() }
                    .accessibilityIdentifier("openChromeStore")
            }
            .padding(.top, Theme.space)
            Text("In every space, never in private windows.").foregroundStyle(theme.muted)
            if chrome.paused, !chrome.items.isEmpty {
                Text(
                    "Updates are waiting. Your proxy rules block the Chrome Web Store or don’t agree on one proxy for it."
                )
                .foregroundStyle(theme.muted)
            }
            ChromeStoreNotice(store: chrome)
            ForEach(chrome.items) { item in
                ChromeExtensionCard(item: item, store: chrome, openSettings: openChromeSettings) {
                    chrome.request(item.id, proxy: proxy)
                    reviewing = true
                }
                .transition(.opacity)
            }
            // Settings has no browser window behind it that could show this.
            .sheet(isPresented: $reviewing) { ChromeInstallView(store: chrome) }
            .onChange(of: chrome.phase) { _, phase in if phase == .idle { reviewing = false } }
            if chrome.items.isEmpty, !chrome.unreadable {
                Text("Open an extension’s page in the store, then choose Add to Plume.")
                    .foregroundStyle(theme.muted)
            }
        }
    #endif

    // Only the offline preview has no host but still shows a card.
    private var samples: [BrowserAddon]? {
        #if DEBUG
            guard CommandLine.arguments.contains("-preview-extensions") else { return nil }
            let application = URL(filePath: "/Applications/Garden Filter.app", directoryHint: .isDirectory)
            return BrowserAddon(
                application: application,
                plugin: application.appending(path: "Contents/PlugIns/Filter.appex", directoryHint: .isDirectory),
                applicationID: "example.garden", pluginID: "example.garden.filter", developer: "EXAMPLE001"
            ).map { [$0] }
        #else
            return nil
        #endif
    }

    private func state(_ addon: BrowserAddon, host: ExtensionHost?) -> AddonState {
        #if DEBUG
            if host == nil, CommandLine.arguments.contains("-preview-extensions") {
                return .review(
                    ExtensionRights(
                        permissions: ["declarativeNetRequest", "scripting", "storage"],
                        sites: ["<all_urls>"]))
            }
        #endif
        return host?.states[addon] ?? .off
    }
}
