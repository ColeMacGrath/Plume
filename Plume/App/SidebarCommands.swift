import SwiftUI

/// The browser menus for the focused Mac or iPad window.
struct SidebarCommands: Commands {
    /// User-selected bindings shared by all browser windows.
    let preferences: SettingsModel

    #if os(macOS)
        @Environment(\.openWindow) private var openWindow
        @Environment(\.openSettings) private var openSettings
        @FocusedValue(\.sidebarActions) private var actions
        @FocusedValue(\.locationPrompt) private var locationPrompt

        private var active: SidebarActions? { actions?.blocked == false ? actions : nil }
        private var tabs: TabsModel? { active?.tabs }
        /// Whether the address can be read and changed, which doesn’t wait for the page.
        private var editable: Bool { active?.browser.map { $0.phase != .failed } == true }
        private var page: BrowserModel? { active?.browser?.phase == .ready ? active?.browser : nil }

    #else
        @FocusedValue(Stage.self) private var stage
        @FocusedValue(\.dismissBrowserWindow) private var dismissWindow
        private var active: Stage? { stage?.commandTarget }
        private var tabs: TabsModel? { active?.browser.tabs }
        private var tab: TouchTab? { active?.browser.tab }
    #endif

    var body: some Commands {
        let openTabs = tabs?.openTabs ?? []
        #if os(macOS)
            CommandGroup(replacing: .appInfo) {
                Button("About Plume") { openWindow(id: "about") }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Window") { openWindow(id: "ordinary") }.keyboardShortcut("n")
                Button("New Private Window") { openWindow(id: "private") }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("New tab") {
                    if actions?.commandPresented == true { actions?.newTab?() } else { active?.newTab?() }
                }
                .keyboardShortcut("t")
                .disabled(
                    actions?.commandPresented != true
                        && (active?.newTab == nil || (tabs?.session.tabs.count ?? 1000) >= 1000)
                )
                if actions?.privateTransfers != nil {
                    Button("Downloads") { active?.privateTransfers?() }
                        .disabled(active?.privateTransfers == nil)
                }
                closeCommands
            }
        #else
            CommandGroup(after: .appSettings) {
                Button("Browser Settings…") { active?.sheet = .settings }
                    .disabled(active == nil)
                Button("Site permissions") { active?.sheet = .setting(.permissions) }
                    .disabled(active == nil)
            }
            CommandGroup(after: .newItem) {
                Button("New tab") {
                    if stage?.card == .search, stage?.acceptsCommands == true {
                        stage?.closeCard()
                    } else if let active {
                        active.newSearch(from: active.commandOrigin)
                    }
                }
                .keyboardShortcut("t")
                .disabled(!canSearch)
                Button("New private tab") {
                    if let active { active.newPrivateTab(from: active.commandOrigin) }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(active == nil)
                Button("Downloads") { active?.sheet = .downloads }
                    .disabled(active == nil)
            }
            CommandGroup(replacing: .saveItem) {
                Button("Close") { active?.closeShortcut(dismissWindow) }
                    .keyboardShortcut("w")
                    .disabled(active == nil)
                closeCommands
                Button("Close all tabs", role: .destructive) { active?.isClosingAll = true }
                    .disabled(openTabs.count < 2)
            }
        #endif
        CommandGroup(after: .undoRedo) {
            Button("Undo Close Tab", action: undoClose)
                .keyboardShortcut("t", modifiers: [.shift, .command])
                .disabled(!canUndo || (tabs?.session.tabs.count ?? 0) >= 1000)
            Button("Redo Close Tab", action: redoClose)
                .disabled(tabs?.canReclose != true)
        }
        CommandMenu("Page") {
            Button("Show Start Page", action: startPage)
                .keyboardShortcut("h", modifiers: [.control, .command])
                .disabled(!canStart)
            #if os(macOS)
                if let locationPrompt {
                    Button("Allow Location Once", systemImage: "location") {
                        guard let page = actions?.browser?.navigation,
                            let model = page.devices as? SitePanelModel, !model.showingQuitWarning,
                            model.prompt(for: page) == locationPrompt, page.canAnswerDevice
                        else { return }
                        model.allowLocation(locationPrompt, on: page, for: .once)
                    }
                    .keyboardShortcut("a", modifiers: [.shift, .command])
                }
            #endif
            Button("Edit address", action: edit)
                .keyboardShortcut("l").disabled(!canEdit)
            Button("Back", action: back)
                .keyboardShortcut(.leftArrow, modifiers: [.option, .command]).disabled(!canGoBack)
            Button("Forward", action: forward)
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command]).disabled(!canGoForward)
            Button("Reload", action: reload)
                .keyboardShortcut("r").disabled(!canReload)
            Button("Stop", action: stop)
                .keyboardShortcut(".").disabled(!isLoading)
            Divider()
            #if os(macOS)
                #if !PLUME_STORE
                    Button {
                        page?.swapEngine()
                    } label: {
                        if page?.navigation.engine == .chromium {
                            Text("Open in WebKit")
                        } else {
                            Text("Open in Chromium")
                        }
                    }
                    .keyboardShortcut("e", modifiers: [.option, .command])
                    .disabled(page?.canSwapEngine != true)
                    Picker(
                        "Engine for This Site",
                        selection: Binding(get: { page?.siteEngine }, set: { page?.setSiteEngine($0) })
                    ) {
                        if let parent = page?.inheritedEngine {
                            Text("Same as \(parent.site)").tag(EngineKind?.none)
                        } else {
                            Text("Same as Space").tag(EngineKind?.none)
                        }
                        ForEach(EngineKind.allCases, id: \.self) { kind in
                            Text(kind.title).tag(EngineKind?.some(kind))
                        }
                    }
                    .disabled(page?.navigation.secureSite == nil || page?.navigation.engines?.available != true)
                    Divider()
                #endif
                Button("Website JavaScript") { page?.navigation.showingScripts.toggle() }
                    .keyboardShortcut("j", modifiers: [.option, .command])
                    .disabled(page?.navigation.siteDetailsSite == nil || page?.phase != .ready)
                Button("Float video window") { active?.floatVideo?() }
                    .disabled(!videoAvailable || active?.floatVideo == nil)
                Button("Full-screen video") { page?.navigation.video.begin() }
                    .disabled(!videoAvailable)

            #else
                Button("Find on page") {
                    guard let active, active.readablePage != nil else { return }
                    active.browser.tab.document?.find()
                }
                .keyboardShortcut("f")
                .disabled(active?.readablePage == nil)
                Button("Site settings") { active?.open(.site) }
                    .keyboardShortcut("j", modifiers: [.option, .command])
                    .disabled(tab?.isBlank != false)
            #endif
        }
        CommandMenu("Spaces") {
            Button("Manage spaces", action: manageSpaces)
                .keyboardShortcut("m", modifiers: [.control, .command])
                .disabled(!canManage)
            Button("Previous space") { advanceSpace(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.control, .option, .command])
                .disabled(!canAdvance)
            Button("Next space") { advanceSpace(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.control, .option, .command])
                .disabled(!canAdvance)
        }
        CommandMenu("Tabs") {
            Menu("Switch to tab") {
                if let tabs {
                    ForEach(openTabs.enumerated(), id: \.element.id) { index, tab in
                        let command = Button {
                            guard self.tabs === tabs, tabs.openTabs.contains(where: { $0.id == tab.id }) else { return }
                            tabs.select(tab.id)
                        } label: {
                            if tab.id == tabs.session.selection {
                                Label(tabs.caption(for: tab), systemImage: "checkmark")
                            } else {
                                Text(verbatim: tabs.caption(for: tab))
                            }
                        }
                        if let number = TabsModel.openTabShortcut(at: index, count: openTabs.count) {
                            command.keyboardShortcut(KeyEquivalent(Character(String(number))))
                        } else {
                            command
                        }
                    }
                    #if os(iOS)
                        if !openTabs.isEmpty, openTabs.count < 9 {
                            Divider()
                            Button("Last tab") { self.tabs?.selectOpenTab(9) }.keyboardShortcut("9")
                        }
                    #endif
                }
            }
            .disabled(openTabs.isEmpty)
            #if os(iOS)
                Button("Next tab") { active?.cycleTab(1) }
                    .keyboardShortcut(.tab, modifiers: .control)
                    .disabled(openTabs.count < 2)
                Button("Previous tab") { active?.cycleTab(-1) }
                    .keyboardShortcut(.tab, modifiers: [.shift, .control])
                    .disabled(openTabs.count < 2)
            #endif
            Divider()
            Button(action: toggleSplit) {
                if tabs?.grouped == true { Text("Leave split view") } else { Text("Split view") }
            }
            .keyboardShortcut("2", modifiers: [.command, .control])
            .disabled(tabs?.grouped != true && !canSplit)
            Button("Swap sides") { tabs?.swapSides() }
                .disabled(tabs?.grouped != true)
            Button("Switch sides") {
                if let tabs, let id = tabs.session.selection, let other = tabs.pair?.other(id) { tabs.select(other) }
            }
            .keyboardShortcut("1", modifiers: [.command, .control])
            .disabled(tabs?.pair == nil)
            Button("All tabs", action: overview)
                .keyboardShortcut("\\", modifiers: [.command, .shift])
                .disabled(!canShowOverview)
            Button("Focus tabs", action: focusTabs)
                .keyboardShortcut(preferences.keys(.focus)).disabled(!canFocusTabs)
            Button(action: pin) {
                if pinned { Text("Unpin tab") } else { Text("Pin tab") }
            }
            .keyboardShortcut(preferences.keys(.pin))
            .disabled(!canPin || tabs?.selected?.transient == true)
            Button {
                tabs?.toggleAwake()
            } label: {
                if tabs?.selected?.keepAwake == true { Text("Allow sleep") } else { Text("Keep awake") }
            }
            .disabled(tabs?.session.selection == nil || tabs?.selected?.transient == true)
        }
        CommandMenu("Library") {
            Button("History") { library(.history) }
                .keyboardShortcut(preferences.keys(.history))
                .disabled(!hasLibrary)
            Button("Bookmarks") { library(.bookmarks) }
                .keyboardShortcut(preferences.keys(.bookmarks))
                .disabled(!hasLibrary)
            #if os(macOS)
                Button("Tab notifications") { page?.navigation.showingAlerts = true }
                    .disabled(
                        actions?.library == nil
                            || !(page?.navigation.canStartAlerts == true || page?.navigation.alertsActive == true))
            #endif
            Button("Link rules", action: links).disabled(!hasLibrary)
            Button("Archived tabs") { library(.archive) }.disabled(!hasLibrary)
            Button("Add bookmark", action: bookmark)
                .keyboardShortcut("d").disabled(!canBookmark)
        }
        #if os(macOS)
            CommandGroup(after: .windowArrangement) {
                Button("Extensions") { show(.extensions) }
                #if !PLUME_STORE
                    Button("Proxy & Kill Switch") {
                        preferences.selectPrivacy(.proxy)
                        openSettings()
                    }
                #endif
                Button("Location Access") {
                    preferences.selectPrivacy(.sites)
                    openSettings()
                }
            }
        #endif
        CommandGroup(after: .sidebar) {
            Button(action: toggleSidebar) {
                if sidebarShown { Text("Hide Sidebar") } else { Text("Show Sidebar") }
            }
            .keyboardShortcut(preferences.keys(.sidebar))
            .disabled(!canToggleSidebar)
            #if os(macOS)
                Button {
                    active?.flip?()
                } label: {
                    if actions?.full != false { Text("Show Icons Only") } else { Text("Show Full Sidebar") }
                }
                .disabled(active?.flip == nil)
            #else
                Button("Layout") { active?.open(.layout) }.disabled(active?.canUseMac != true)
            #endif
        }
    }

    @ViewBuilder private var closeCommands: some View {
        Button("Close tab", action: closeTab)
            .keyboardShortcut(preferences.keys(.close))
            .disabled(tabs?.session.selection == nil)
        if hasWindow {
            Button("Close Window", action: closeWindow)
                .keyboardShortcut("w", modifiers: [.command, .shift])
                .disabled(active == nil)
        }
    }
}

#if os(macOS)
    extension SidebarCommands {
        private var hasWindow: Bool { actions != nil }
        private func closeTab() { tabs?.closeSelected() }
        private func closeWindow() { NSApplication.shared.keyWindow?.performClose(nil) }
        private var canUndo: Bool { tabs?.canReopen == true || (tabs != nil && tabs?.session.selection == nil) }
        private func undoClose() {
            if tabs?.canReopen == true { tabs?.undoClose() } else { tabs?.reopenPin() }
        }
        private func redoClose() { tabs?.redoClose() }
        private var canStart: Bool { active?.showStartPage != nil }
        private func startPage() { active?.showStartPage?() }
        private var canEdit: Bool { editable || tabs?.usesStartPage == true }
        private func edit() { active?.edit() }
        private var canGoBack: Bool { page?.navigation.canGoBack == true || active?.returnToShelf != nil }
        private func back() {
            if page?.navigation.canGoBack == true { page?.perform(.back) } else { active?.returnToShelf?() }
        }
        private var canGoForward: Bool { page?.navigation.canGoForward == true }
        private func forward() { page?.perform(.forward) }
        private var canReload: Bool { actions?.reloadTarget != nil || tabs?.localPage != nil }
        private func reload() {
            if let file = tabs?.localPage { file.reload() } else { actions?.reloadTarget?.perform(.reload) }
        }
        private var isLoading: Bool { page?.navigation.isLoading == true }
        private func stop() { page?.perform(.stop) }
        private var canManage: Bool { active?.spaces != nil }
        private func manageSpaces() { active?.spaces?() }
        private var canAdvance: Bool { active?.advanceSpace != nil }
        private func advanceSpace(_ direction: Int) { active?.advanceSpace?(direction) }
        private var canSplit: Bool { tabs?.canStartGroup == true }
        private func toggleSplit() {
            if tabs?.grouped == true { tabs?.separate() } else { tabs?.beginSplit() }
        }
        private var canShowOverview: Bool { actions?.showOverview != nil }
        private func overview() { actions?.showOverview?() }
        private var canFocusTabs: Bool { tabs != nil }
        private func focusTabs() { active?.browse() }
        private var pinned: Bool { tabs?.selected?.pinned == true }
        private var canPin: Bool { tabs?.session.selection != nil }
        private func pin() { tabs?.togglePin() }
        private var hasLibrary: Bool { active?.library != nil }
        private func library(_ collection: LibraryCollection) { active?.library?(collection, false) }
        private var canBookmark: Bool { hasLibrary }
        private func bookmark() { active?.library?(.bookmarks, true) }
        private func links() { show(.links) }
        private var sidebarShown: Bool { actions?.fixed == true }
        private var canToggleSidebar: Bool { active != nil }
        private func toggleSidebar() { active?.toggle() }

        private func show(_ pane: SettingsModel.Pane) {
            preferences.pane = pane
            openSettings()
        }

        private var videoAvailable: Bool {
            guard tabs?.grouped != true, let page, case .web = page.navigation.location else { return false }
            return !page.navigation.isLoading && page.navigation.failure == nil
        }
    }
#else
    extension SidebarCommands {
        private var hasWindow: Bool { dismissWindow != nil }
        private func closeTab() {
            if let active { active.closeTab(active.browser.tab, from: active.commandOrigin) }
        }
        private func closeWindow() {
            if active != nil { dismissWindow?() }
        }
        private var canSearch: Bool {
            if stage?.card == .search { return stage?.acceptsCommands == true }
            return (tabs?.session.tabs.count ?? 1000) < 1000
        }
        private var canUndo: Bool { tabs?.canReopen == true && active?.browser.space.isPrivate == false }
        private func undoClose() {
            guard let active, canUndo else { return }
            if active.browser.closed != nil { active.undoClose(from: active.commandOrigin) } else { tabs?.undoClose() }
        }
        private func redoClose() { active?.browser.redoClose() }
        private var canStart: Bool { canSearch && tab?.isBlank == false }
        private func startPage() { if let active { active.newTab(from: active.commandOrigin) } }
        private var canEdit: Bool { active != nil }
        private func edit() { active?.open(.search) }
        private var canGoBack: Bool { tab?.canGoBack == true }
        private func back() { if let active { active.goBack(from: active.commandOrigin) } }
        private var canGoForward: Bool { tab?.canGoForward == true }
        private func forward() { if let active { active.goForward(from: active.commandOrigin) } }
        private var canReload: Bool { tab?.isBlank == false && !isLoading }
        private func reload() { if let active { active.reload(from: active.commandOrigin) } }
        private var isLoading: Bool { tab?.isLoading == true }
        private func stop() { tab?.stop() }
        private var canManage: Bool { active != nil }
        private func manageSpaces() { active?.sheet = .spaces }
        private var canAdvance: Bool {
            guard let browser = active?.browser else { return false }
            return !browser.space.isPrivate && browser.root.directory.listings.count > 1
        }
        private func advanceSpace(_ direction: Int) { active?.advanceSpace(direction) }
        private var canSplit: Bool { active?.canSplitPage == true }
        private func toggleSplit() {
            if active?.browser.pair != nil { active?.leaveSplit() } else { active?.splitPage() }
        }
        private var canShowOverview: Bool {
            guard let stage, stage.acceptsCommands, !stage.isMac, stage.card == nil else { return false }
            return stage.isGridOpen || !stage.isGridShown
        }
        private func overview() {
            guard canShowOverview else { return }
            if stage?.isGridOpen == true { stage?.closeGrid() } else { stage?.openGrid() }
        }
        private var canFocusTabs: Bool { canToggleSidebar }
        private func focusTabs() {
            guard let active, active.isMac else { return }
            active.animate(Feel.page) { active.isSidebarShown = true }
            active.tabFocusRequest += 1
        }
        private var pinned: Bool { tab?.isPinnedHere == true }
        private var canPin: Bool { hasLibrary && tab?.canPin == true }
        private func pin() { if canPin, let tab { active?.togglePin(tab) } }
        private var hasLibrary: Bool { active?.browser.space.isPrivate == false }
        private func library(_ collection: LibraryCollection) {
            guard hasLibrary else { return }
            active?.sheet =
                switch collection {
                case .history: .history
                case .bookmarks: .bookmarks
                case .archive: .archive
                }
        }
        private var canBookmark: Bool { hasLibrary && tab?.page?.secureSite != nil }
        private func bookmark() { if let tab { active?.addBookmark(tab) } }
        private func links() { if hasLibrary { active?.sheet = .setting(.links) } }
        private var sidebarShown: Bool { canToggleSidebar && active?.isSidebarShown == true }
        private var canToggleSidebar: Bool { active?.isMac == true }
        private func toggleSidebar() {
            if let active, active.isMac { active.animate(Feel.page) { active.isSidebarShown.toggle() } }
        }
    }
#endif
