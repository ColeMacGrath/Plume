import SwiftUI

extension FocusedValues {
    /// SwiftUI’s dismissal action from the browser window that owns the menu.
    @Entry var dismissBrowserWindow: DismissWindowAction?
}

/// One window: a first picture at once, then the space with its tabs.
struct TouchWindow: View {
    /// What opens the storage.
    let launch: TouchLaunch
    @SceneStorage("windowID") private var windowID: String?
    @SceneStorage("spaceID") private var spaceID: String?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(HomeActions.self) private var actions: HomeActions?
    @State private var restored = false
    @State private var stage: Stage?
    @State private var links = IncomingLinks()

    var body: some View {
        ZStack {
            if let stage {
                WindowShortcuts(stage: stage)
                StageView(stage: stage)
                    .modifier(StageSheets(stage: stage, sync: launch.sync))
                    .modifier(PageQuestions(stage: stage))
                    .modifier(Housekeeping(stage: stage))
                    .modifier(StorageNotice(stage: stage, leavesBackups: launch.leavesBackups))
                    .modifier(SyncNotice(model: launch.sync, isActive: phase == .active))
                    .modifier(SearchEngineQuestion())
                    .modifier(CloseAllQuestion(stage: stage))
                    .modifier(RestoreQuestion(stage: stage, restores: launch.restores))
                    .modifier(ClipboardWatch(stage: stage))
                    .modifier(PrivateLock(stage: stage))
                    .onChange(of: stage.browser.space.id) {
                        stage.isClosingAll = false
                        if !stage.browser.space.isPrivate { spaceID = stage.browser.space.id.uuidString }
                    }
            } else {
                FirstPicture()
            }
        }
        .focusedSceneValue(\.dismissBrowserWindow, dismissWindow)
        .environment(links)
        .onOpenURL { links.receive($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { links.continueBrowsing($0) }
        .task {
            let sessions = await launch.open()
            guard stage == nil, !Task.isCancelled else { return }
            let browser = TouchBrowser(sessions, restores: launch.restores)
            stage = Stage(browser, settings: launch.settings)
            let id = await browser.open(windowID.flatMap(UUID.init), last: spaceID.flatMap(UUID.init))
            if let id { windowID = id.uuidString }
            restored = true
            #if DEBUG
                // A test opens its own offline pages: -uitest-open <address>, as often as needed.
                let words = CommandLine.arguments
                for index in words.indices.dropLast() where words[index] == "-uitest-open" {
                    if let url = URL(string: words[index + 1]) { links.receive(url) }
                }
                if words.contains("-uitest-local-html") { links.receiveExample() }
                // Pinned sites that nobody opened: -uitest-pins <number>.
                if let index = words.firstIndex(of: "-uitest-pins"), index + 1 < words.count {
                    for number in 0..<(Int(words[index + 1]) ?? 0) {
                        guard let address = AddressInput.destination("pin\(number).example"),
                            let id = browser.tabs.openTab(address, selecting: false)
                        else { break }
                        browser.tabs.togglePin(id)
                        browser.tabs.close(id)
                    }
                }
                // The Mac style on an iPad: -uitest-layout mac.
                if UserDefaults.standard.string(forKey: "uitest-layout") == "mac" { launch.settings.layoutStyle = .mac }
                // One screen of the app at once: -uitest-sheet <name>.
                if let index = words.firstIndex(of: "-uitest-sheet"), index + 1 < words.count {
                    let sheets: [String: StageSheet] = [
                        "downloads": .downloads, "history": .history, "bookmarks": .bookmarks, "archive": .archive,
                        "spaces": .spaces, "settings": .settings,
                    ]
                    // A page that arrives closes what is open, so the screen waits for the ones above.
                    let limit = ContinuousClock.now + .seconds(5)
                    while !links.pending.isEmpty, .now < limit {
                        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    }
                    stage?.sheet = sheets[words[index + 1]]
                }
            #endif
        }
        .modifier(IncomingPages(stage: stage, links: links, isRestored: restored))
        .onChange(of: homeAction, initial: true) {
            guard homeAction != nil, let stage, let action = actions?.take() else { return }
            stage.perform(action)
        }
    }

    private var homeAction: HomeAction? {
        // It waits with the window while a question is open, so the choice isn’t lost.
        guard restored, phase == .active, stage?.acceptsHomeAction == true, links.pending.isEmpty else { return nil }
        return actions?.pending
    }
}

/// Archives old tabs and ends expired permissions, well after the first page had its turn.
private struct Housekeeping: ViewModifier {
    let stage: Stage
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    @Environment(\.scenePhase) private var phase

    private struct Trigger: Equatable {
        let space: UUID
        let days: Int
    }

    func body(content: Content) -> some View {
        let browser = stage.browser
        let isReady = phase == .active && browser.tabs.ready && !browser.space.isPrivate
        content.task(id: isReady ? Trigger(space: browser.space.id, days: archiveDays) : nil, priority: .utility) {
            guard isReady else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            browser.sessions.permissions.expireLocations()
            guard archiveDays > 0, let source = LibraryAccess.ordinary(browser.sessions) else { return }
            await source.archive(from: browser.tabs, days: archiveDays)
        }
    }
}

/// Connects the page on screen to the questions it may ask, and shows them.
///
/// Pages can change several times in one moment, such as when other apps hand over several links. `onChange` can skip
/// the last of those changes, which would leave the page unable to ask for anything. Views that come and go with the
/// page always end on the right one.
private struct PageQuestions: ViewModifier {
    let stage: Stage

    func body(content: Content) -> some View {
        let browser = stage.browser
        content
            .background {
                // Private pages may not use the camera, the microphone or the location.
                if !browser.space.isPrivate, let page = browser.tab.page {
                    PageConnection(page: page, permissions: browser.sessions.permissions).id(ObjectIdentifier(page))
                }
                if stage.isAsking(browser.tab) {
                    Color.clear
                        .onAppear { stage.ask(true) }
                        .onDisappear { stage.ask(false) }
                }
            }
    }
}
