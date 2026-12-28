import SwiftUI

/// Actions belonging to the focused browser window, independent of the key view.
struct SidebarActions {
    /// Whether another presentation owns the window, including permission and quit decisions.
    let suspended: Bool
    /// Whether ordinary tab and page commands must stay unavailable.
    var blocked: Bool { suspended || browser?.navigation.showingScripts == true }

    /// The ready document that may reload, including from its own site controls.
    var reloadTarget: BrowserModel? {
        guard !suspended, let browser, browser.phase == .ready, !browser.navigation.isLoading else { return nil }
        if browser.navigation.showingScripts && browser.navigation.scriptSite == nil { return nil }
        return browser
    }

    /// Whether a sidebar column is reserved.
    let fixed: Bool
    /// The current tab list.
    let tabs: TabsModel
    /// The selected page, if open.
    let browser: BrowserModel?
    /// Adds or removes the reserved column.
    let toggle: () -> Void
    /// Whether the column shows the names of the tabs.
    var full = true
    /// Changes between the full sidebar and its icons.
    var flip: (() -> Void)?
    /// Opens the address field without changing the document width.
    let edit: () -> Void
    /// Opens the list for arrow-key selection.
    let browse: () -> Void
    /// Returns to the source shelf when no history entry precedes the page.
    var returnToShelf: (() -> Void)?
    /// Opens the command bar even with the sidebar hidden.
    var newTab: (() -> Void)?
    /// Whether Command-T can dismiss this window's visible command field.
    var commandPresented = false
    /// Reveals the native start page without closing open documents.
    var showStartPage: (() -> Void)?
    /// Shows a space’s library, optionally starting a bookmark.
    var library: ((LibraryCollection, Bool) -> Void)?
    /// Opens the directory in an ordinary window.
    var spaces: (() -> Void)?
    /// Moves one space in display order.
    var advanceSpace: ((Int) -> Void)?
    /// Toggles the selected window's card grid when no other command has priority.
    var showOverview: (() -> Void)?
    /// Offers the verified playing page a compact window.
    var floatVideo: (() -> Void)?
    /// Opens the current private window's own transfer sheet, even when empty.
    var privateTransfers: (() -> Void)?
}

extension FocusedValues {
    /// The keyboard commands for the active browser window.
    @Entry var sidebarActions: SidebarActions?
}

/// Keeps a single set of commands in the menu bar across sidebar presentations.
struct SidebarCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @FocusedValue(\.sidebarActions) private var actions
    @FocusedValue(\.locationPrompt) private var locationPrompt

    /// User-selected bindings shared by all browser windows.
    let preferences: SettingsModel

    private var active: SidebarActions? { actions?.blocked == false ? actions : nil }
    private var tabs: TabsModel? { active?.tabs }
    /// Whether the address can be read and changed, which doesn’t wait for the page.
    private var editable: Bool { active?.browser.map { $0.phase != .failed } == true }
    private var page: BrowserModel? { active?.browser?.phase == .ready ? active?.browser : nil }

    var body: some Commands {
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
            Button("Close tab") { tabs?.closeSelected() }
                .keyboardShortcut(preferences.keys(.close))
                .disabled(tabs?.session.selection == nil)
            if actions != nil {
                Button("Close Window") { NSApplication.shared.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(active == nil)
            }
        }
        CommandGroup(after: .undoRedo) {
            Button("Undo Close Tab") {
                if tabs?.canReopen == true { tabs?.undoClose() } else { tabs?.reopenPin() }
            }
            .keyboardShortcut("t", modifiers: [.shift, .command])
            .disabled(
                tabs == nil || (tabs?.canReopen != true && tabs?.session.selection != nil)
                    || (tabs?.session.tabs.count ?? 0) >= 1000)
            Button("Redo Close Tab") { tabs?.redoClose() }
                .disabled(tabs?.canReclose != true)
        }
        CommandMenu("Page") {
            Button("Show Start Page") { active?.showStartPage?() }
                .keyboardShortcut("h", modifiers: [.control, .command])
                .disabled(active?.showStartPage == nil)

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
            Button("Edit address") { active?.edit() }
                .keyboardShortcut("l")
                .disabled(!editable && active?.tabs.usesStartPage != true)
            Button("Back") {
                if page?.navigation.canGoBack == true { page?.perform(.back) } else { active?.returnToShelf?() }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.option, .command])
            .disabled(page?.navigation.canGoBack != true && active?.returnToShelf == nil)
            Button("Forward") { page?.perform(.forward) }
                .keyboardShortcut(.rightArrow, modifiers: [.option, .command])
                .disabled(page?.navigation.canGoForward != true)
            Button("Reload") {
                if let file = tabs?.localPage { file.reload() } else { actions?.reloadTarget?.perform(.reload) }
            }
            .keyboardShortcut("r").disabled(actions?.reloadTarget == nil && tabs?.localPage == nil)
            Button("Stop") { page?.perform(.stop) }
                .keyboardShortcut(".").disabled(page?.navigation.isLoading != true)
            Divider()
            #if !PLUME_STORE
                Button {
                    page?.swapEngine()
                } label: {
                    if page?.navigation.engine == .chromium { Text("Open in WebKit") } else { Text("Open in Chromium") }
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
        }
        CommandMenu("Spaces") {
            Button("Manage spaces") { active?.spaces?() }
                .keyboardShortcut("m", modifiers: [.control, .command])
                .disabled(active?.spaces == nil)
            Button("Previous space") { active?.advanceSpace?(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.control, .option, .command])
                .disabled(active?.advanceSpace == nil)
            Button("Next space") { active?.advanceSpace?(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.control, .option, .command])
                .disabled(active?.advanceSpace == nil)
        }
        CommandMenu("Tabs") {
            Menu("Switch to tab") {
                if let tabs {
                    let items = tabs.openTabs
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, tab in
                        let command = Button {
                            guard tabs.openTabs.contains(where: { $0.id == tab.id }) else { return }
                            tabs.select(tab.id)
                        } label: {
                            if tab.id == tabs.session.selection {
                                Label(tabs.caption(for: tab), systemImage: "checkmark")
                            } else {
                                Text(verbatim: tabs.caption(for: tab))
                            }
                        }
                        if let number = TabsModel.openTabShortcut(at: index, count: items.count) {
                            command.keyboardShortcut(KeyEquivalent(Character(String(number))))
                        } else {
                            command
                        }
                    }
                }
            }
            .disabled(tabs?.openTabs.isEmpty != false)
            Divider()
            Button {
                if tabs?.grouped == true {
                    tabs?.separate()
                } else {
                    tabs?.beginSplit()
                }
            } label: {
                if tabs?.grouped == true { Text("Leave split view") } else { Text("Split view") }
            }
            .keyboardShortcut("2", modifiers: [.command, .control])
            .disabled(tabs?.grouped != true && tabs?.canStartGroup != true)
            Button("Swap sides") { tabs?.swapSides() }
                .disabled(tabs?.grouped != true)
            Button("Switch sides") {
                if let tabs, let id = tabs.session.selection, let other = tabs.pair?.other(id) { tabs.select(other) }
            }
            .keyboardShortcut("1", modifiers: [.command, .control])
            .disabled(tabs?.pair == nil)
            Button("All tabs") { actions?.showOverview?() }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
                .disabled(actions?.showOverview == nil)
            Button("Focus tabs") { active?.browse() }
                .keyboardShortcut(preferences.keys(.focus)).disabled(tabs == nil)
            Button {
                tabs?.togglePin()
            } label: {
                if tabs?.selected?.pinned == true { Text("Unpin tab") } else { Text("Pin tab") }
            }
            .keyboardShortcut(preferences.keys(.pin))
            .disabled(tabs?.session.selection == nil || tabs?.selected?.transient == true)
            Button {
                tabs?.toggleAwake()
            } label: {
                if tabs?.selected?.keepAwake == true { Text("Allow sleep") } else { Text("Keep awake") }
            }
            .disabled(tabs?.session.selection == nil || tabs?.selected?.transient == true)
        }
        CommandMenu("Library") {
            Button("History") { actions?.library?(.history, false) }
                .keyboardShortcut(preferences.keys(.history))
                .disabled(actions?.blocked != false || actions?.library == nil)
            Button("Bookmarks") { actions?.library?(.bookmarks, false) }
                .keyboardShortcut(preferences.keys(.bookmarks))
                .disabled(actions?.blocked != false || actions?.library == nil)
            Button("Tab notifications") { page?.navigation.showingAlerts = true }
                .disabled(
                    actions?.library == nil
                        || !(page?.navigation.canStartAlerts == true || page?.navigation.alertsActive == true))
            Button("Link rules") { show(.links) }
                .disabled(actions?.blocked != false || actions?.library == nil)
            Button("Archived tabs") { actions?.library?(.archive, false) }
                .disabled(actions?.blocked != false || actions?.library == nil)
            Button("Add bookmark") { actions?.library?(.bookmarks, true) }
                .keyboardShortcut("d")
                .disabled(actions?.blocked != false || actions?.library == nil)
        }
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
        CommandGroup(after: .sidebar) {
            Button {
                actions?.toggle()
            } label: {
                if actions?.fixed == true { Text("Hide Sidebar") } else { Text("Show Sidebar") }
            }
            .keyboardShortcut(preferences.keys(.sidebar))
            .disabled(actions?.blocked != false)
            Button {
                active?.flip?()
            } label: {
                if actions?.full != false { Text("Show Icons Only") } else { Text("Show Full Sidebar") }
            }
            .disabled(active?.flip == nil)
        }
    }

    private func show(_ pane: SettingsModel.Pane) {
        preferences.pane = pane
        openSettings()
    }

    private var videoAvailable: Bool {
        guard tabs?.grouped != true, let page, case .web = page.navigation.location else { return false }
        return !page.navigation.isLoading && page.navigation.failure == nil
    }
}
