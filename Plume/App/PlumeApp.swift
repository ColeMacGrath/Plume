import SwiftUI

/// The SwiftUI application that opens the browser windows.
///
/// The system restores browser windows using ``MainWindow``. Settings routes preferences to the last ordinary space.
struct PlumeApp: App {
    @NSApplicationDelegateAdaptor private var launch: BrowserLaunch
    @Environment(\.openWindow) private var openWindow
    #if DEBUG
        /// Creates the app, with what a UI test asks for.
        init() {
            UITestOptions.applyAppearance()
        }
    #endif
    private var preferences: SettingsModel { launch.preferences }

    private func links(_ sessions: WindowSessions) -> some View {
        let directory = sessions.directory
        let model = sessions.linkRules
        return LinkRulesView(model: model, spaces: directory.listings.map { .init(id: $0.id, name: $0.name) })
            .task {
                await directory.load()
                #if DEBUG
                    if CommandLine.arguments.contains("-preview-rules"), model.rows.isEmpty {
                        await model.load()
                        await model.replace([
                            LinkRule(
                                id: "meet.example", target: .space(directory.listings.last?.id ?? directory.initial)),
                            LinkRule(id: "journal.example", target: .space(directory.initial)),
                        ])
                    }
                #endif
            }
    }

    var body: some Scene {
        WindowGroup(id: "ordinary") {
            #if DEBUG
                if CommandLine.arguments.contains("-preview-rules"), let sessions = launch.sessions {
                    links(sessions)
                        .background(.background, in: RoundedRectangle(cornerRadius: Theme.indent))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            LinearGradient(colors: Theme.shelfTiles, startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                } else if CommandLine.arguments.contains("-preview-extensions") {
                    #if !PLUME_STORE
                        ExtensionsSample().frame(
                            maxWidth: Theme.commandWidth, maxHeight: Theme.commandHeight * 2
                        )
                        .background(.background, in: RoundedRectangle(cornerRadius: Theme.indent))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            LinearGradient(
                                colors: [Theme.shelfTiles[3], Theme.shelfTiles[4]],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                    #endif
                } else if CommandLine.arguments.contains("-preview-login") {
                    SignInPreview()
                } else if CommandLine.arguments.contains("-preview-private"), let sessions = launch.sessions {
                    PrivateWindow(sessions: sessions)
                        .background(
                            LinearGradient(colors: Theme.shelfTiles, startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                } else if let raw = UserDefaults.standard.string(forKey: "preview-status"),
                    let screen = SampleScreen(rawValue: raw)
                {
                    TestScreens(initial: screen, appearance: CommandLine.arguments.contains("dark") ? .dark : .light)
                } else {
                    OrdinaryWindow(launch: launch).environment(preferences)
                }
            #else
                OrdinaryWindow(launch: launch).environment(preferences)
            #endif
        }
        .commands {
            SidebarCommands(preferences: preferences)
            ReadingCommands()
            #if DEBUG
                TestScreenCommands()
            #endif
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: ["*"])
        .restorationBehavior(.automatic)
        .defaultSize(width: Theme.window.width, height: Theme.window.height)

        WindowGroup("Private window", id: "private") {
            ready { PrivateWindow(sessions: $0).environment(preferences) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: Theme.window.width, height: Theme.window.height + Theme.row)

        #if DEBUG
            Window("Test Screens", id: "test-screens") { TestScreens() }
                .defaultLaunchBehavior(.suppressed)
                .restorationBehavior(.disabled)
                .windowResizability(.contentMinSize)
        #endif

        // The same mode always comes back to the same window.
        WindowGroup("Feather game", id: "game", for: GameMode.self) { mode in
            GameWindow(mode: mode.wrappedValue ?? .forgotten)
        }
        // A link from another app must never end up in the game.
        .handlesExternalEvents(matching: [])
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: Theme.gameWindow.width, height: Theme.gameWindow.height)
        .commandsRemoved()

        Window("About Plume", id: "about") {
            ready { sessions in
                #if PLUME_STORE
                    AboutWindow()
                #else
                    AboutWindow(updates: sessions.updates, proxy: sessions.proxy)
                #endif
            }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView(model: preferences, play: { openWindow(id: "game", value: GameMode.saved) }) {
                DefaultBrowser()
                #if PLUME_STORE
                    SyncView(model: launch.sync)
                #else
                    SyncView(model: launch.sync, showPrivacy: showRouting)
                #endif
            } detail: { pane in
                ready { sessions in
                    settingsDetail(pane, sessions: sessions)
                        .task { await sessions.directory.load() }
                }
            } trailing: {
                DownloadSettings(location: .shared)
                Section { WebsiteLinks { launch.sessions?.directory.openPage($0) ?? false } }
            }
        }
        .windowResizability(.contentSize)

        #if DEBUG
            Window("Mini window", id: "mini") {
                ready { sessions in
                    MiniWindow(queue: sessions.mini, directory: sessions.directory)
                }
            }
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .windowResizability(.contentMinSize)
            .defaultSize(width: Theme.commandWidth, height: Theme.commandWidth)
        #endif

        Window("Downloads", id: "downloads") {
            ready { sessions in
                #if DEBUG
                    if CommandLine.arguments.contains("-preview-transfers") {
                        DownloadsView(model: DownloadsModel.example())
                    } else {
                        DownloadsView(model: (sessions.directory.focused ?? sessions).downloads)
                    }
                #else
                    DownloadsView(model: (sessions.directory.focused ?? sessions).downloads)
                #endif
            }
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .defaultSize(width: Theme.commandWidth, height: Theme.commandHeight)
        .windowResizability(.contentMinSize)

    }

    #if !PLUME_STORE
        private func showRouting() { preferences.selectPrivacy(.proxy) }
    #endif

    @ViewBuilder private func settingsDetail(_ pane: SettingsModel.Pane, sessions: WindowSessions) -> some View {
        let directory = sessions.directory
        let current = directory.focused ?? sessions
        if directory.loaded, let profile = directory.settingsProfile {
            switch pane {
            case .extensions:
                #if PLUME_STORE
                    ExtensionsView(
                        resolveHost: { current.space.extensions },
                        openSettings: { addon, host in await directory.openSettings(addon, host: host) },
                        spaceName: profile.name
                    )
                    .id(profile.id)
                #else
                    ExtensionsView(
                        resolveHost: { current.space.extensions },
                        openSettings: { addon, host in await directory.openSettings(addon, host: host) },
                        chrome: current.space.engines?.available == true ? .shared : nil,
                        openChromeSettings: directory.openChromeSettings, browseStore: directory.openChromeStore,
                        proxy: sessions.proxy, spaceName: profile.name
                    )
                    .id(profile.id)
                #endif
            case .links:
                links(sessions)
            case .spaces:
                SpacesView(
                    items: directory.listings, selected: profile.id, initial: directory.initial,
                    cleanupPending: directory.cleanupPending,
                    save: { await directory.save($0, removing: $1) }, choose: nil
                )
                .id(profile.id)
            case .privacy:
                @Bindable var preferences = self.preferences
                #if PLUME_STORE
                    SitePreferences(
                        section: $preferences.privacySection,
                        privateHardening: preferences.privateHardening, spaceHardening: current.hardening?.scope,
                        model: current.permissions, exceptions: current.httpExceptions, rules: current.scripts,
                        spaceID: profile.id, logins: current.space.logins, work: current.space.work,
                        spaceName: profile.name, htmlPermissions: current.space.proxyBridge?.htmlPermissions
                    )
                    .id(profile.id)
                #else
                    SitePreferences(
                        section: $preferences.privacySection,
                        privateHardening: preferences.privateHardening, spaceHardening: current.hardening?.scope,
                        model: current.permissions, exceptions: current.httpExceptions, rules: current.scripts,
                        proxy: sessions.proxy, spaceID: profile.id, engines: current.space.engines,
                        logins: current.space.logins, work: current.space.work, colors: current.space.colors,
                        selectEngine: { directory.selectEngine($0, for: current) }, spaceName: profile.name,
                        htmlPermissions: current.space.proxyBridge?.htmlPermissions
                    )
                    .id(profile.id)
                #endif
            case .general, .shortcuts:
                EmptyView()
            }
        } else if directory.failed {
            SceneMessage("Spaces are unavailable.", scene: .unavailable)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private func ready<Content: View>(@ViewBuilder _ content: (WindowSessions) -> Content) -> some View {
        if let sessions = launch.sessions {
            content(sessions)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}
