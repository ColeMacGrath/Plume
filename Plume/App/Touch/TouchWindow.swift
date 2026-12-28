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
                    .modifier(StorageNotice(stage: stage))
                    .modifier(SyncNotice(model: launch.sync, isActive: phase == .active))
                    .modifier(CloseAllQuestion(stage: stage))
                    .modifier(ClipboardWatch(stage: stage))
                    .modifier(PrivateLock(stage: stage))
                    .onChange(of: stage.browser.space.id) {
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
            await launch.open()
            guard stage == nil, let sessions = launch.sessions else { return }
            let browser = TouchBrowser(sessions)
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
                // One screen of the app at once: -uitest-sheet <name>.
                if let index = words.firstIndex(of: "-uitest-sheet"), index + 1 < words.count {
                    let sheets: [String: StageSheet] = [
                        "downloads": .downloads, "history": .history, "bookmarks": .bookmarks, "archive": .archive,
                        "spaces": .spaces, "settings": .settings,
                    ]
                    stage?.sheet = sheets[words[index + 1]]
                }
            #endif
        }
        .modifier(IncomingPages(stage: stage, links: links))
        .onChange(of: homeAction, initial: true) {
            guard homeAction != nil, let stage, let action = actions?.take() else { return }
            stage.perform(action)
        }
    }

    private var homeAction: HomeAction? {
        guard restored, phase == .active, stage?.browser.tabs.ready == true, links.pending.isEmpty else { return nil }
        return actions?.pending
    }
}

/// Opens links from other apps once the tabs are back.
private struct IncomingPages: ViewModifier {
    let stage: Stage?
    let links: IncomingLinks

    /// Each change looks at the waiting links again.
    private struct Trigger: Equatable {
        let space: UUID
        let arrivals: Int
    }

    func body(content: Content) -> some View {
        let isReady = stage?.browser.tabs.ready == true && !links.pending.isEmpty
        content.task(id: isReady ? stage.map { Trigger(space: $0.browser.space.id, arrivals: links.arrivals) } : nil) {
            guard isReady, let stage else { return }
            // One pass opens them all. SwiftUI drops a trigger that changes too often within one frame.
            while !Task.isCancelled, let next = links.pending.first {
                guard await isPlaced(next, on: stage) else { return }
                open(links.pending.removeFirst(), on: stage)
            }
        }
    }

    /// Brings the space of a link to the screen.
    ///
    /// - Parameters:
    ///   - destination: The next link.
    ///   - stage: The window.
    /// - Returns: False when the link waits for another space, or nothing can be opened here.
    private func isPlaced(_ destination: IncomingLinks.Destination, on stage: Stage) async -> Bool {
        let browser = stage.browser
        // Another app never opens anything in private browsing.
        var space = browser.space.isPrivate ? browser.spaces.first?.id : nil
        if case .web(let address) = destination {
            let rules = browser.root.linkRules
            await rules.load()
            guard !Task.isCancelled else { return false }
            // A rule that names a browser of a Mac has no meaning here.
            if case .space(let id) = rules.match(address), browser.spaces.contains(where: { $0.id == id }) {
                space = id
            }
        }
        if let space, space != browser.space.id {
            browser.select(space)
            if browser.space.id == space { return false }
        }
        guard !browser.space.isPrivate else {
            links.pending.removeAll()
            links.rejected = true
            return false
        }
        return true
    }

    private func open(_ destination: IncomingLinks.Destination, on stage: Stage) {
        let middle = CGPoint(x: stage.window.size.width / 2, y: stage.window.size.height / 2)
        switch destination {
        case .web(let address):
            if !links.pending.isEmpty {
                // Only the last of several links is shown. The others are saved and load once they’re opened.
                if !stage.browser.tabs.openTab(address, selecting: false) { links.rejected = true }
            } else if stage.browser.tab.isBlank {
                stage.go(to: address)
            } else {
                stage.newTab(address, from: middle)
            }
        case .file(let file):
            let tabs = stage.browser.tabs
            if !tabs.openFile(
                file, proxy: stage.browser.sessions.space.proxyBridge, open: ExternalLinks.follow(in: tabs, links))
            {
                links.rejected = true
            }
        }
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
            .onChange(of: stage.downloads.arrival) { _, arrival in
                guard let arrival, stage.downloads.consume(arrival) else { return }
                stage.say(String(localized: "Download started"), opening: .downloads)
            }
    }
}
