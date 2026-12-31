import SwiftUI
#if DEBUG
    import os
#endif

/// Connects the tab list to the selected page in one window.
struct MainWindow: View {
    private let isPrivate: Bool
    private let privateDownloads: DownloadsModel?
    @State private var showingDownloads = false
    @AppStorage("archiveUnusedAfterDays") private var archiveDays = 0
    private var libraryAccess: LibraryAccess? { isPrivate ? nil : LibraryAccess.ordinary(sessions) }
    private let original: WindowSessions
    @State private var sessions: WindowSessions
    @State private var currentProfile: UUID
    @State private var spaceWindow = UUID()
    @State private var editingSpaces = false
    @State private var requestedSpace: UUID?
    @State private var previous: [UUID: (WindowSessions, TabsModel)] = [:]
    private var directory: SpaceDirectory? { isPrivate ? nil : original.directory }
    private var listing: SpaceListing? { directory?.listings.first { $0.id == currentProfile } }
    private var spaceName: String {
        if let directory, directory.failed && !directory.loaded { return String(localized: "Spaces are unavailable.") }
        return listing?.name ?? String(localized: "Personal")
    }
    @SceneStorage("tabWindow") private var windowID = ""
    @State private var tabs: TabsModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.appearsActive) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var still: Bool {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-still") { return true }
        #endif
        return reduceMotion
    }
    #if DEBUG
        @State private var sidebar = SidebarPresentation(fixed: !CommandLine.arguments.contains("-uitest-hidden"))
    #else
        @State private var sidebar = SidebarPresentation()
    #endif
    @State private var sidebarWidth = SidebarWidth()
    /// When a drag last crossed into another size, so the edge catches up with the pointer smoothly.
    @State private var snapped: ContinuousClock.Instant?
    @SceneStorage("sidebar") private var savedSidebar = ""
    @Environment(\.openSettings) private var openSettings
    @Environment(SettingsModel.self) private var preferences: SettingsModel?
    @Environment(\.openWindow) private var openScene
    @State private var command = false
    @State private var startSearch: (frame: CGRect, draft: String)?
    @State private var overview = TabOverview()
    @State private var recent = RecentCycle()
    @State private var floatingVideo = FloatingVideoModel()
    @State private var splitFrame = CGRect.null
    @State private var library: LibraryBrowser?
    @State private var trip: ShelfTrip?
    @State private var shelfExit = ShelfExit()
    @State private var revealingPage = false
    #if !PLUME_STORE
        private var safeBrowsing: Bool { SafeBrowsing.shared.enabled }
    #else
        private let safeBrowsing = false
    #endif
    @State private var captureID: UUID?
    @State private var searchRequest = 0
    @State private var editRequest = 0
    @State private var browseRequest = 0
    @State private var editingAddress = false
    @State private var updated = false
    /// What the notice beside Downloads says.
    @State private var ticket = DownloadTicket()

    /// Creates a window with its own browser or a supplied preview.
    ///
    /// - Parameters:
    ///   - sessions: The registry for ordinary windows.
    ///   - browser: An optional page supplied by a preview.
    ///   - temporary: An isolated private session, with no ordinary page services.
    init(sessions: WindowSessions, browser: BrowserModel? = nil, temporary: PrivateSession? = nil) {
        original = sessions
        _sessions = State(initialValue: sessions)
        _currentProfile = State(initialValue: temporary == nil ? sessions.directory.initial : UUID())
        isPrivate = temporary != nil
        privateDownloads = temporary?.downloads
        if let temporary {
            _tabs = State(initialValue: temporary.tabs)
            return
        }
        _tabs = State(initialValue: Self.makeTabs(sessions, browser: browser))
    }

    private static func makeTabs(_ sessions: WindowSessions, browser: BrowserModel? = nil) -> TabsModel {
        #if DEBUG
            let fixture = CommandLine.arguments.contains {
                $0.hasPrefix("-uitest-") && $0 != "-uitest-appearance" && $0 != "-uitest-hidden"
            }
            let start =
                browser == nil
                && (!fixture || CommandLine.arguments.contains("-uitest-start")
                    || CommandLine.arguments.contains("-uitest-native"))
            var failOnce = CommandLine.arguments.contains("-uitest-page-failure")
            let delay: Duration = CommandLine.arguments.contains("-uitest-sleep") ? .seconds(1) : .seconds(300)
        #else
            let start = true
            let delay: Duration = .seconds(300)
        #endif
        let tabs = TabsModel(store: sessions.windowStore, delay: delay, usesStartPage: start) {
            [space = sessions.space, services = PageServices(sessions)] restoration in
            #if DEBUG
                if failOnce {
                    failOnce = false
                    #if !PLUME_STORE
                        if CommandLine.arguments.contains("-uitest-proxy-return"),
                            restoration.address?.authority == "tidewater.example"
                        {
                            let server = ProxyEndpoint(name: "Offline", host: "127.0.0.1", port: 9)
                            var policy = ProxyConfigurationSet()
                            policy.endpoints = [server]
                            if let rule = ProxyRule(rawPattern: "tidewater.example", action: .proxy(server.id)) {
                                policy.globalRules = [rule]
                                let proxy = ProxyController(initial: policy)
                                let storage = WebKitStorage()
                                storage.proxy = WebKitProxyBridge(controller: proxy, spaceID: nil)
                                var offline = true
                                proxy.fixtureProbe = { _ in
                                    defer { offline = CommandLine.arguments.contains("-uitest-stays-offline") }
                                    if !offline { try? await Task.sleep(for: .seconds(2)) }
                                    return offline ? .unreachable : .reachable(milliseconds: 1)
                                }
                                if CommandLine.arguments.contains("-uitest-proxy-cef") {
                                    let page = ChromiumPage(storage: storage, space: nil, restoration: restoration)
                                    return BrowserModel(engine: page)
                                }
                                return BrowserModel(engine: WebKitPage(storage: storage, restoration: restoration))
                            }
                        }
                    #endif
                    let model = FakePage.preview(phase: .failed)
                    model.navigation.failure = PageFailure.allCases.first {
                        CommandLine.arguments.contains("-uitest-" + $0.rawValue)
                    }
                    return model
                }
            #endif
            let model = browser ?? Self.makeBrowser(restoration, in: space, services: services)
            services.connect(model)
            return model
        }
        #if !PLUME_STORE
            tabs.extensionSpace = { [weak space = sessions.space] in space?.chromeSpace }
        #endif
        return tabs
    }

    private func keepIncoming(
        _ address: WebAddress, space: UUID, authorization: ExternalAppCallback?, loopback: LoopbackReturn? = nil
    ) async -> Bool {
        func available() -> Bool {
            guard !isPrivate, !Task.isCancelled, tabs.ready, !command, library == nil, !editingSpaces,
                !showingDownloads, recent.items.isEmpty, overview.token == nil,
                !sessions.permissions.showingQuitWarning,
                let directory, directory.loaded, !directory.busy,
                directory.listings.contains(where: { $0.id == space })
            else { return false }
            if let page = tabs.current?.navigation {
                return page.peek == nil && !page.video.presenting && !page.showingScripts && !page.showingAlerts
                    && page.panels.question == nil && page.panels.popup == nil
                    && sessions.permissions.prompt(for: page) == nil
            }
            return true
        }
        guard available() else { return false }
        if space != currentProfile, !tabs.calls.isEmpty, let directory {
            // Changing spaces ends every call of this window, and nobody chose that here.
            let link: IncomingLinks.Destination =
                if let authorization {
                    .authorization(address, authorization)
                } else if let loopback { .loopback(address, loopback) } else { .web(address) }
            guard let hasWindow = directory.handOver(link, to: space, from: spaceWindow) else { return false }
            if !hasWindow { openScene(id: "ordinary") }
            return true
        }
        if space != currentProfile { await switchSpace(space) }
        guard currentProfile == space, available() else { return false }
        return ExternalLinks.openTab(
            address, in: tabs, authorization: authorization, loopback: loopback, newTab: true)
    }

    private func advanceSpace(_ direction: Int) {
        guard let list = directory?.listings, list.count > 1,
            let index = list.firstIndex(where: { $0.id == currentProfile })
        else { return }
        requestedSpace = list[(index + direction + list.count) % list.count].id
    }

    private func switchSpace(_ id: UUID) async {
        guard !isPrivate, id != currentProfile, tabs.ready, let directory,
            let next = directory.select(id, in: spaceWindow)
        else { return }
        let outgoing = tabs.current?.navigation
        outgoing?.dismissPanels()
        outgoing?.extensionFocus?(false)
        for call in tabs.calls { call.endCall() }
        outgoing?.revoke()
        outgoing?.revokeLocation()
        previous[currentProfile] = (sessions, tabs)
        // A deleted space can come back through sync with the same identifier. Its old tabs must not.
        previous = previous.filter { item in directory.listings.contains { $0.id == item.key } }
        let kept = previous.removeValue(forKey: id)
        let target = kept.flatMap { $0.0 === next ? $0.1 : nil } ?? Self.makeTabs(next)
        currentProfile = id
        sessions = next
        tabs = target
        trip = nil
        captureID = nil
        editingAddress = false
        if !target.ready {
            await next.finishClosing()
            guard !Task.isCancelled, tabs === target, sessions === next else { return }
            let window = next.attach(nil, tabs: target)
            await next.restore(target, as: window, fresh: target.usesStartPage)
        }
    }

    private static func makeBrowser(
        _ restoration: PageRestoration, in space: SpacesModel, services: PageServices
    ) -> BrowserModel {
        #if DEBUG
            #if !PLUME_STORE
                let chromiumRetry =
                    CommandLine.arguments.contains("-uitest-proxy-cef")
                    && restoration.address?.authority == "tidewater.example" && restoration.engine == .chromium
                let chromiumFixture = CommandLine.arguments.firstIndex(of: "-uitest-chromium").flatMap {
                    CommandLine.arguments.dropFirst($0 + 1).first
                }
                let engineSwitch =
                    CommandLine.arguments.contains("-uitest-engine-switch") && restoration.engine == .chromium
                if chromiumRetry || engineSwitch || chromiumFixture == "http://127.0.0.1:18081/fixture",
                    let url = URL(string: "http://127.0.0.1:18081/fixture"),
                    url.path() == "/fixture", let address = WebAddress(url),
                    let visit = WebAddress.submitted(url, typed: true)?.upgrade
                {
                    let fixture = PageRestoration(address: address, httpVisit: visit, engine: .chromium)
                    return BrowserModel(
                        engine: ChromiumPage(storage: WebKitStorage(), space: nil, restoration: fixture),
                        restoration: fixture)
                }
                let fixtures = [
                    "fullscreen", "unsent", "drag", "print", "spelling", "login", "passkey", "reading", "playback",
                ]
                if let chromiumFixture, fixtures.contains(chromiumFixture),
                    let address = AddressInput.destination("https://plume-call.invalid/" + chromiumFixture)
                {
                    // Choosing WebKit for the page must really leave Chromium.
                    if restoration.engine == .webKit {
                        return BrowserModel(
                            engine: WebKitPage(restoration: restoration, simulated: UITestOptions.shore))
                    }
                    // The Debug engine answers this reserved host itself.
                    let fixture = PageRestoration(address: address, engine: .chromium)
                    return BrowserModel(
                        engine: ChromiumPage(storage: space.fixtureStorage, space: nil, restoration: fixture),
                        restoration: fixture)
                }
            #endif
            if CommandLine.arguments.contains("-uitest-start") || CommandLine.arguments.contains("-uitest-native")
                || CommandLine.arguments.contains("-uitest-sidebar")
            {
                if let html = FakeSite.document(restoration.address?.authority) {
                    let engine = WebKitPage(restoration: restoration, simulated: html)
                    engine.offlinePictureFixture = true
                    return BrowserModel(engine: engine)
                }
                let heavyPin =
                    restoration.address?.authority == "maps.example"
                    && CommandLine.arguments.contains("-uitest-heavy-pin")
                if restoration.address?.authority == "tidewater.example" || heavyPin {
                    return BrowserModel(engine: WebKitPage(restoration: restoration, simulated: UITestOptions.shore))
                }
                if restoration.address?.authority == "stars.example" {
                    return BrowserModel(engine: WebKitPage(restoration: restoration, simulated: UITestOptions.stars))
                }
                if CommandLine.arguments.contains("-uitest-tab-picture"), let address = restoration.address,
                    ["mail.example", "calendar.example"].contains(address.authority),
                    let url = URL(string: "https://\(address.authority)/"), let fixture = WebAddress(url),
                    address.url == url || address.url.absoluteString == "https://\(address.authority)"
                {
                    let mail = address.authority == "mail.example"
                    let title = mail ? "Field Notes Mail" : "Field Notes Calendar"
                    let color = mail ? "#ef10ee" : "#18f015"
                    let html = """
                        <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                        <title>\(title)</title>
                        <style>
                        body {margin:0;font:18px/1.5 system-ui;background:light-dark(white,#17191c);color:light-dark(#16191c,#f5f5f5)}
                        header {padding:24px 32px;min-height:35vh;box-sizing:border-box;background:\(color);color:black}
                        main {padding:24px 32px} h1 {margin-top:0} input {font:inherit;padding:8px}
                        input::placeholder {color:light-dark(#474d54,#d0d5da);opacity:1}
                        </style>
                        <header><h1>\(title)</h1><p>Offline field notes</p></header>
                        <main><form role="search"><label>Search notes <input type="search" name="search_query" placeholder="Filter" autocomplete="off"></label></form>
                        <nav contenteditable="false"><label><input type="checkbox"> Filters</label></nav>
                        <label>Volume <input type="range"></label>
                        <div hidden><iframe title="Hidden frame" srcdoc="Offline notes"></iframe></div>
                        <ul><li>Notes from the shore</li></ul></main>
                        """
                    let engine = WebKitPage(restoration: PageRestoration(address: fixture), simulated: html)
                    engine.offlinePictureFixture = true
                    return BrowserModel(engine: engine)
                }
                if CommandLine.arguments.contains("-uitest-local-link"), let visit = restoration.httpVisit {
                    // plume-allow: Both documents are simulated in memory with all external resources denied.
                    let link = "http://172.20.2.3:9001/"
                    let html = """
                        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'">
                        <body><a target="_blank" rel="noopener" href="\(link)">Open service</a></body>
                        """
                    let response = visit.plain.port == 9001 ? "<body>Service loaded</body>" : html
                    let engine = WebKitPage(restoration: restoration, simulated: response)
                    return BrowserModel(engine: engine, restoration: restoration)
                }
                if CommandLine.arguments.contains("-uitest-router-certificate"),
                    let review = restoration.address?.routerReview
                {
                    let model = FakePage.preview(phase: .failed)
                    model.navigation.failure = .certificate
                    model.navigation.replacePage = { _ in }
                    model.navigation.offerRouterReview(review, failed: review.secure)
                    return model
                }
                if restoration.address?.upgrade?.direct == true {
                    return BrowserModel(engine: FakePage(), restoration: restoration)
                }
                let page = FakePage.preview("Saved page")
                if let address = restoration.address { page.navigation.location = .web(address, secure: false) }
                return page
            }
            if CommandLine.arguments.contains("-uitest-resize"), let address = AddressInput.destination("shore.example")
            {
                return BrowserModel(
                    engine: WebKitPage(restoration: PageRestoration(address: address), simulated: UITestOptions.shore))
            }
            if CommandLine.arguments.contains("-uitest-fullscreen"),
                let address = AddressInput.destination(
                    (CommandLine.arguments.contains("-uitest-long-site")
                        ? String(repeating: "wetlands.", count: 20) : "")
                        + "gallery.example:8443")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                    <title>Another site</title>
                    <style>
                    body { font: 20px system-ui; margin: 0; }
                    main { height: 60vh; display: grid; place-content: center; text-align:center;
                           color: white; background: linear-gradient(120deg, #112230, #145757); }
                    button { font:inherit; padding: 10px 18px }
                    </style>
                    <main><p>Herons at dusk</p><button disabled>Waiting</button></main>
                    <script>
                    const panel = document.querySelector('main');
                    const button = document.querySelector('button');
                    document.addEventListener('keydown', event => {
                        if (event.key === 'Escape') event.preventDefault();
                    });
                    document.onfullscreenchange = () => {
                        button.textContent = document.fullscreenElement ? 'Expanded' : 'Returned to page';
                    };
                    panel.requestFullscreen().catch(() => {
                        button.textContent = 'Open gallery';
                        button.disabled = false;
                        button.onclick = () => panel.requestFullscreen();
                    });
                    </script></html>
                    """
                return BrowserModel(engine: WebKitPage(restoration: PageRestoration(address: address), simulated: html))
            }
            // The page itself comes from -uitest-page.
            if CommandLine.arguments.contains("-preview-arrival"),
                let address = AddressInput.destination("upload.example/")
            {
                return BrowserModel(engine: space.page(restoring: PageRestoration(address: address)))
            }
            if CommandLine.arguments.contains("-uitest-upload"),
                let address = AddressInput.destination("upload.example/")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">
                    <title>Offline file test</title>
                    <style>body{font:18px system-ui;margin:12vh auto;padding:2em;max-width:32em}
                    h1{font:42px Georgia}button{font:inherit;padding:.4em 1em}</style>
                    <h1>Offline file test</h1>
                    <p>Use only a disposable test file. Nothing leaves this page.</p>
                    <button>Pick a test file</button><input type="file" hidden>
                    <p role="status" id="result">No file chosen</p>
                    <a href="https://upload.example/related">Related article</a>
                    <script>
                    const input = document.querySelector('input');
                    const result = document.querySelector('#result');
                    document.querySelector('button').onclick = () => input.click();
                    input.oncancel = () => result.textContent = 'Selection cancelled';
                    input.onchange = async () => {
                        const file = input.files[0];
                        try {
                            const match = input.files.length === 1 && file.name.startsWith('Flight-') && file.size === 6
                                && await file.text() === 'Herons';
                            result.textContent = match ? 'One test file received' : 'Unexpected file';
                        } catch { result.textContent = 'File unreadable'; }
                        input.value = '';
                    };
                    </script></html>
                    """
                let engine = space.page(restoring: PageRestoration(address: address), simulated: html)
                engine.uploadExample = address
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-passkey"),
                let address = AddressInput.destination("login.example/")
            {
                let engine = WebKitPage(
                    storage: space.fixtureStorage, restoration: PageRestoration(address: address),
                    simulated: UITestOptions.passkey)
                engine.uploadExample = address
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-login"),
                let address = AddressInput.destination("login.example/")
            {
                let engine = WebKitPage(
                    storage: space.fixtureStorage, restoration: PageRestoration(address: address),
                    simulated: UITestOptions.login)
                engine.uploadExample = address
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-scripts"),
                let address = AddressInput.destination("birds.example")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <title>Field notebook</title>
                    <style>body{font:18px system-ui;margin:0;padding:2em;box-sizing:border-box;min-height:100vh;
                    display:flex;flex-direction:column;align-items:flex-start;justify-content:flex-end}
                    h1{font:42px Georgia;margin:0}button{font:inherit;padding:.4em 1em}</style>
                    <h1>Field notebook</h1><p id="state">Notebook is read-only</p>
                    <button disabled>Count a bird</button>
                    <script>
                    const button = document.querySelector('button');
                    const label = document.querySelector('p');
                    label.textContent = 'Ready to count';
                    button.disabled = false;
                    button.onclick = () => { label.textContent = 'One bird recorded'; };
                    </script></html>
                    """
                return BrowserModel(
                    engine: space.page(restoring: PageRestoration(address: address), simulated: html))
            }
            if CommandLine.arguments.contains("-uitest-video"),
                let encoded = ProcessInfo.processInfo.environment["PLUME_TEST_VIDEO"],
                let clip = Data(base64Encoded: encoded),
                let address = AddressInput.destination("video.example")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <video controls muted autoplay loop aria-label="Teal" width="640" src="data:video/mp4;base64,\(clip.base64EncodedString())"></video>
                    """
                return BrowserModel(engine: WebKitPage(restoration: PageRestoration(address: address), simulated: html))
            }
            if CommandLine.arguments.contains("-preview-floating") { return FakePage.website() }
            if CommandLine.arguments.contains("-preview-alerts") {
                let sample = FakePage.website(long: CommandLine.arguments.contains("-preview-long-site"))
                sample.navigation.runningScripts = true
                sample.navigation.canAnswer = { true }
                sample.navigation.installSignals = { _, _ in true }
                sample.navigation.showingAlerts = true
                return sample
            }
            if CommandLine.arguments.contains("-uitest-permission") {
                let model = FakePage.website()
                model.navigation.scripts = ScriptPolicy.preview(available: true, failure: nil)
                return model
            }
            if CommandLine.arguments.contains("-uitest-panels") {
                let engine = WebKitPage()
                engine.showFormExample = true
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-opening-address"),
                let address = AddressInput.destination("birds.example")
            {
                let model = BrowserModel(engine: FakePage(), restoration: PageRestoration(address: address))
                model.navigation.progress = 0.1
                return model
            }
            if CommandLine.arguments.contains("-uitest-site-details-loading") {
                let model = FakePage.website()
                model.navigation.scripts = ScriptPolicy.preview(available: true, failure: nil)
                model.navigation.progress = 0.45
                model.navigation.certificate = {
                    ConnectionInfo(subject: "Offline test certificate", expiry: nil)
                }
                return model
            }
            if CommandLine.arguments.contains("-uitest-loading-address") {
                return FakePage.website(progress: 0.45)
            }
            if CommandLine.arguments.contains("-uitest-navigation") {
                return FakePage.preview("Offline navigation")
            }
        #endif
        return services.page(restoration)
    }

    private var shelfActions: ShelfActions {
        ShelfActions(
            move: { pin, next in tabs.move(pin, before: next, pinned: true) },
            remove: { pin, _ in tabs.togglePin(pin.id) },
            edit: { id in tabs.editingPin = tabs.session.tabs.first { $0.id == id } })
    }

    private var shelf: [ShelfPin] {
        tabs.session.tabs.prefix(while: \.pinned).compactMap { tab in
            guard let site = tab.savedAddress?.authority ?? tab.address?.authority else { return nil }
            let badge = tabs.decoration(for: tab.id)
            return ShelfPin(
                id: tab.id, title: tab.pinCaption ?? badge.title, site: site, image: tabs.pinImage(for: tab),
                open: tab.state != .closed, editable: tabs.canEdit(tab))
        }
    }

    private func focusSearch() {
        if sidebar.temporary { sidebar.reset() }
        searchRequest += 1
    }

    private func relinquishPageInput() -> Bool {
        tabs.current?.relinquishInput() != false && tabs.companion?.relinquishInput() != false
    }

    private func showStartPage() {
        guard relinquishPageInput(), tabs.showStartPage() else { return }
        captureID = nil
        trip = nil
        focusSearch()
    }

    private func openPin(_ pin: ShelfPin, icon: CGRect) {
        #if DEBUG
            if pin.site == "maps.example", CommandLine.arguments.contains("-uitest-heavy-pin") {
                OSSignposter(subsystem: "Plume", category: .pointsOfInterest).emitEvent("Offline pin selected")
            }
        #endif
        var route = ShelfTrip(home: tabs.session.selection, pin: pin, icon: icon, still: still)
        tabs.select(pin.id)
        guard tabs.session.selection == pin.id else { return }
        if !still && tabs.allowsPictures { route.picture = (tabs.current as? BrowserModel)?.picture }
        trip = route
    }

    private func beginReturn(picture: NSImage? = nil) {
        captureID = nil
        guard var route = trip, tabs.session.selection == route.pin.id, tabs.current?.navigation.canGoBack == false,
            let home = tabs.returnToShelf(route.home)
        else {
            trip = nil
            return
        }
        route.home = home
        guard !still else { trip = nil; return }
        route.picture = picture
        route.flight = GenieFlight(from: 1, to: 0, start: .now, seconds: Theme.genie)
        trip = route
    }

    private func returnToShelf() {
        guard captureID == nil else { return }
        if still || !tabs.allowsPictures { beginReturn() } else { captureID = UUID() }
    }

    private func reverseTrip() {
        guard var route = trip, let flight = route.flight else { return }
        revealingPage = false
        let reversed = flight.reversed(at: .now)
        if reversed.to == 0 {
            guard let home = tabs.returnToShelf(route.home) else { trip = nil; return }
            route.home = home
        } else {
            tabs.select(route.pin.id)
            guard tabs.session.selection == route.pin.id else { trip = nil; return }
        }
        route.flight = reversed
        trip = route
    }

    private func showLibrary(_ collection: LibraryCollection, editing: Bool) {
        guard library == nil, tabs.ready, let source = libraryAccess else { return }
        let site: WebAddress?
        if case .web(let address, true) = tabs.current?.navigation.location { site = address } else { site = nil }
        let browser = LibraryBrowser(
            store: source.store, space: source.space, recorder: sessions.history,
            current: site, collection: collection, lookup: sessions.space.removal)
        browser.visitsDeleted = { [weak sessions] in sessions?.forgetClosedTabs() }
        browser.restoreTab = { [weak tabs, $library] entry in
            guard let tabs, let site = entry.destination, let id = tabs.restoreArchived(site) else { return false }
            $library.wrappedValue = nil
            Task {
                await tabs.flush()
                guard tabs.ready, !tabs.hasUnsavedChanges, tabs.session.tabs.contains(where: { $0.id == id }) else {
                    return
                }
                // Keep the archive copy if the new tab could not be saved.
                try? await source.store.deleteArchived(entry, space: source.space)
            }
            return true
        }
        if editing { browser.action = .edit(nil) }
        library = browser
    }

    private func float(_ page: PageNavigation) {
        guard !isPrivate, let site = page.secureSite, !page.paired else { return }
        page.video.begin(site: site) { [floatingVideo, still] window in
            guard floatingVideo.enter(window) else { return nil }
            return { floatingVideo.restore(still: still) }
        }
    }

    /// Opens the feather game in its own window.
    ///
    /// A private window’s game leaves nothing behind.
    private func play() { openScene(id: "game", value: isPrivate ? GameMode.forgotten : .saved) }

    /// Opens the game if a person typed its hidden word.
    private func plays(_ typed: String) -> Bool {
        guard GameWord.matches(typed) else { return false }
        play()
        return true
    }

    private func presentCommand() {
        if command { command = false; return }
        guard tabs.usesStartPage else { tabs.add(); return }
        guard relinquishPageInput() else { return }
        captureID = nil
        trip?.settle()
        if sidebar.temporary { sidebar.reset() }
        command = true
    }

    private func performCommand(_ action: CommandMatch.Action) {
        command = false
        switch action {
        case .tab(let id): tabs.select(id)
        case .inside(let id, let token, let phrase):
            guard tabs.document(id) == token else { return }
            tabs.select(id)
            guard let browser = tabs.current as? BrowserModel, browser.navigation.searchIdentity == token else {
                return
            }
            browser.finder.show()
            browser.finder.text = phrase
        case .blank: tabs.add()
        case .visit(let site):
            if let visit = site.upgrade, visit.direct, let browser = tabs.current as? BrowserModel,
                browser.navigation.sharesLocalSession(with: visit), browser.navigation.failure == nil,
                browser.submit(visit.plain.absoluteString)
            {
                return
            }
            if startSearch != nil {
                _ = tabs.visitFromStart(site)
                return
            }
            guard tabs.session.tabs.count < 1000 else { return }
            tabs.add()
            _ = tabs.visitFromStart(site)
        }
    }

    private func changeSidebar(_ change: () -> Void) {
        captureID = nil
        trip?.settle()
        withAnimation(still ? nil : .timingCurve(0.3, 0.12, 0.7, 0.88, duration: Theme.slide), change)
        rememberSidebar()
    }

    private func toggleSidebar() {
        changeSidebar {
            if !sidebar.fixed, sidebar.last == .full { sidebar.makeRoom(sidebarWidth) }
            sidebar.toggle()
        }
    }

    private func flipSidebar() {
        changeSidebar { sidebar.flip(sidebarWidth) }
    }

    private func dragSidebar(to edge: CGFloat) {
        var next = sidebar
        let snaps = next.drag(to: edge)
        let now = ContinuousClock.now
        if snaps {
            captureID = nil
            trip?.settle()
            snapped = now
            AlignmentFeedback.tap()
        }
        let settling = snapped.map { $0.duration(to: now) < .seconds(Theme.snap) } == true
        withAnimation(still || !settling ? nil : .spring(duration: Theme.snap, bounce: 0)) {
            if snaps { sidebar = next }
            if next.floating {
                sidebarWidth.follow(edge - Theme.inset)
            } else if next.shown == .full {
                sidebarWidth.follow(edge)
            }
        }
    }

    private func finishSidebarDrag() {
        snapped = nil
        // On its way to the rail the edge passes narrower widths that nobody chose.
        if sidebar.expanded { sidebarWidth.settle() } else { sidebarWidth.restore() }
        rememberSidebar()
    }

    private func rememberSidebar() {
        let choice = SidebarChoice(size: sidebar.size, last: sidebar.last, width: sidebarWidth.resting)
        guard savedSidebar != choice.text else { return }
        savedSidebar = choice.text
        SidebarChoice.recent = choice
    }

    private func restoreSidebar() {
        #if DEBUG
            // Offline checks always start from the same sidebar.
            if CommandLine.arguments.contains(where: { $0.hasPrefix("-uitest-") && $0 != "-uitest-appearance" }),
                !CommandLine.arguments.contains("-uitest-remember")
            {
                return
            }
        #endif
        guard let choice = SidebarChoice(savedSidebar) ?? .recent else { return }
        sidebarWidth.set(choice.width)
        sidebar.restore(choice)
        sidebar.crowd(sidebarWidth.crowded)
    }

    private func editAddress() {
        editRequest += 1
        editingAddress = true
        sidebar.focus(true)
    }

    private func extensionActions(_ host: ExtensionHost) -> some View {
        let origin = tabs.extensionWindow
        let options: (BrowserAddon, URL?, () -> Bool) async -> ExtensionOptions? = {
            [weak directory, weak host] addon, requested, validSource in
            guard let host, let directory else { return nil }
            return await directory.openProviderSettings(
                addon, host: host, from: origin, requested: requested, validSource: validSource)
        }
        return ExtensionButtons(host: host, window: origin, options: options) {
            preferences?.pane = .extensions
            openSettings()
        }
    }

    private var transfers: some View {
        DownloadButton(
            model: privateDownloads ?? sessions.downloads, ticket: ticket, prepare: relinquishPageInput,
            onOpen: { open in
                if sidebar.floating { sidebar.showDownloads(open) }
            },
            present: isPrivate ? { showingDownloads = true } : nil)
    }

    private func isRemembered(_ page: PageNavigation) -> Bool {
        !isPrivate && page.secureSite.map { sessions.permissions.hasChoices(for: $0) } == true
    }

    private func failsThreatCheck(_ page: PageNavigation?) -> Bool {
        #if PLUME_STORE
            return false
        #else
            guard safeBrowsing, let page, page.engine == .chromium, !page.threatChecked, !page.automaticThreatCheck,
                page.failure == nil, case .web = page.location
            else { return false }
            return true
        #endif
    }

    /// Whether the full sidebar shows a message, which the rail announces with a symbol.
    private func needsAttention(_ page: PageNavigation?) -> Bool {
        #if !PLUME_STORE
            if page?.engine == .chromium && sessions.updates.chromiumWarning { return true }
            if failsThreatCheck(page) && page?.checkingThreat == false { return true }
        #endif
        return tabs.storageFailed || updated
            || (!isPrivate && (tabs.archiveFailed || sessions.history?.missedVisit == true))
    }

    /// Whether an update waits, and whether it fixes a security problem.
    private var criticalUpdate: Bool? {
        #if PLUME_STORE
            nil
        #else
            sessions.updates.ready ? sessions.updates.critical : nil
        #endif
    }

    /// Opens the proxy settings, in the version that has them.
    private var openRouting: (() -> Void)? {
        #if PLUME_STORE
            nil
        #else
            {
                preferences?.selectPrivacy(.proxy)
                openSettings()
            }
        #endif
    }

    private func sidebarRail(browser: BrowserModel?, back: (() -> Void)?, blocked: Bool) -> some View {
        let page = browser?.navigation
        return SidebarRail(
            tabs: tabs, browser: browser?.phase == .failed ? nil : browser, isPrivate: isPrivate,
            remembered: page.map(isRemembered) == true, attention: needsAttention(page), criticalUpdate: criticalUpdate,
            back: back,
            spaces: directory?.listings ?? [], selectedSpace: currentProfile, spaceName: spaceName,
            chooseSpace: directory?.busy == false && !blocked ? { requestedSpace = $0 } : nil,
            manageSpaces: manageSpaces, hide: toggleSidebar,
            edit: { if browser == nil { focusSearch() } else { editAddress() } },
            peek: { withAnimation(still ? nil : .smooth(duration: Theme.slide)) { sidebar.peek() } },
            newTab: presentCommand
        ) { transfers }
    }

    private func manageSpaces() {
        preferences?.pane = .spaces
        openSettings()
    }

    private func tabList(manage: (() -> Void)?, blocked: Bool) -> some View {
        let start: (() -> Void)? = !blocked && tabs.canShowStartPage ? { showStartPage() } : nil
        let choose: ((UUID) -> Void)? = directory?.busy == false && !blocked ? { id in requestedSpace = id } : nil
        return TabsView(
            model: tabs, privateWindow: isPrivate, spaceName: spaceName,
            manageSpaces: manage, onBrowse: { sidebar.controlFocus($0) },
            onChooseSpace: { sidebar.showPopover($0) },
            browseOnAppearance: sidebar.focused && !editingAddress, browseRequest: browseRequest,
            newTab: presentCommand,
            showStartPage: start,
            spaces: directory?.listings ?? [], selectedSpace: currentProfile,
            chooseSpace: choose
        ) { transfers }
    }

    #if !PLUME_STORE
        @ViewBuilder private func chromeButtons(
            _ browser: BrowserModel, icons: Int, narrow: Bool, blocked: Bool
        ) -> some View {
            let page = browser.navigation
            if !isPrivate, page.engine == .chromium, page.extensionWindow != nil, sessions.space.chromeSpace != nil {
                ChromeButtons(store: .shared, page: page, indicators: icons, narrow: narrow) {
                    _ = page.openExtension?($0, true)
                } manage: {
                    preferences?.pane = .extensions
                    openSettings()
                }
                .disabled(blocked || browser.phase != .ready)
            }
        }
    #endif

    private func sidebarContent(browser: BrowserModel?, back: (() -> Void)?, covered: Bool, blocked: Bool) -> some View
    {
        let manage: (() -> Void)? = isPrivate ? nil : { manageSpaces() }
        return VStack(spacing: 0) {
            if let browser {
                let page = browser.navigation
                let remembered = isRemembered(page)
                let narrow = sidebarWidth.narrow
                AddressBar(
                    model: browser, sharing: !isPrivate, remembered: remembered, narrow: narrow,
                    onEdit: { editing in
                        sidebar.controlFocus(editing)
                        if !editing { browser.takeInput() }
                    },
                    editOnAppearance: sidebar.focused && editingAddress, editRequest: editRequest, returnToShelf: back,
                    carry: { point, ended in
                        if !ended, let point {
                            tabs.dragPage(to: point)
                        } else if tabs.dropPage(at: point) {
                            AlignmentFeedback.tap()
                        }
                    }, intercept: plays
                ) {
                    let icons = page.permissionIcons(remembered: remembered)
                    // Three icons need the whole row. What a site is using matters more than the extensions menu.
                    if icons > (narrow ? 0 : 2) {
                        EmptyView()
                    } else if !isPrivate, page.engine == .webKit, let host = sessions.space.extensions {
                        extensionActions(host)
                            .disabled(blocked || browser.phase != .ready)
                    } else {
                        #if !PLUME_STORE
                            chromeButtons(browser, icons: icons, narrow: narrow, blocked: blocked)
                        #endif
                    }
                }
                .disabled(browser.phase == .failed)
                .popover(
                    isPresented: Binding(
                        get: { page.showingScripts && page.siteDetailsSite != nil && !covered },
                        set: { if !$0 && !sessions.permissions.showingQuitWarning { page.showingScripts = false } }),
                    attachmentAnchor: .point(UnitPoint(x: 1, y: 0.75)), arrowEdge: .trailing
                ) {
                    if let rules = page.scripts, let site = page.siteDetailsSite {
                        ScriptControls(
                            page: page, rules: rules, site: site, privateWindow: isPrivate,
                            permissions: isPrivate ? nil : sessions.permissions)
                    }
                }
                .id(ObjectIdentifier(browser))
            } else if let file = tabs.localPage {
                Rectangle().fill(.clear).contentShape(Rectangle()).gesture(WindowDragGesture())
                    .frame(height: Theme.header)
                    .accessibilityHidden(true)
                HStack(spacing: Theme.space) {
                    Label("Local HTML", systemImage: "doc.richtext").lineLimit(1)
                        .accessibilityIdentifier("localFileLabel")
                    Spacer(minLength: 0)
                    Button("File permissions", systemImage: "lock.shield") { file.reviewing = true }
                        .labelStyle(.iconOnly).help("File permissions")
                    if file.folder == nil {
                        Button("Choose asset folder…", systemImage: "folder.badge.plus") { file.choosing = true }
                            .labelStyle(.iconOnly).help("Choose asset folder…")
                    } else {
                        Button("Disconnect folder", systemImage: "folder.badge.minus") { file.restrict() }
                            .labelStyle(.iconOnly).help("Disconnect folder")
                    }
                    Button("Reload", systemImage: "arrow.clockwise") { file.reload() }
                        .labelStyle(.iconOnly).help("Reload")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, Theme.inset)
                .frame(height: Theme.site)
                .background(theme.field, in: RoundedRectangle(cornerRadius: Theme.siteRadius))
                .padding(.horizontal, Theme.inset)
            } else if tabs.addonPage {
                Label {
                    #if PLUME_STORE
                        Text("Settings")
                    #else
                        if let name = tabs.extensionPage?.details.name {
                            Text(verbatim: name)
                        } else {
                            Text("Settings")
                        }
                    #endif
                } icon: {
                    Image(systemName: "puzzlepiece.extension")
                }
                .lineLimit(1)
                .frame(height: Theme.header)
            } else if tabs.ready && tabs.usesStartPage {
                StartHeader(focus: focusSearch)
            } else {
                Spacer().frame(height: Theme.header)
            }
            if covered {
                Spacer()
            } else {
                #if !PLUME_STORE
                    if let browser, browser.navigation.engine == .chromium, sessions.updates.chromiumWarning {
                        ChromiumWarning(browser: browser) {
                            tabs.current === browser && sessions.updates.chromiumWarning
                        }
                        .id(browser.navigation.searchIdentity)
                    }
                    if !isPrivate, let page = browser?.navigation, page.secureSite != nil,
                        case .web(let address, _) = page.location, let id = ChromeStore.identifier(on: address.url),
                        sessions.space.chromeSpace != nil
                    {
                        ChromeStoreOffer(id: id, store: .shared, proxy: sessions.proxy)
                    }
                    if let page = browser?.navigation, failsThreatCheck(page) {
                        VStack(alignment: .leading, spacing: Theme.gap) {
                            if page.checkingThreat {
                                Label("Checking with Google…", systemImage: "shield")
                            } else {
                                Label("Safe Browsing unavailable", systemImage: "exclamationmark.shield")
                                let problem: ThreatLookup.Failure =
                                    page.threatFailure == .missingKey && SafeBrowsing.shared.connected
                                    ? .pending : page.threatFailure
                                Text(problem.explanation).foregroundStyle(theme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                if SafeBrowsing.shared.connected, page.threatFailure != .unsupported {
                                    Button("Check This Page") { page.retryThreatCheck?() }
                                        .disabled(page.awaitingSiteCommit)
                                }
                            }
                        }
                        .font(.callout).foregroundStyle(theme.ink)
                        .padding(Theme.gap)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.gap))
                        .padding(.horizontal, Theme.gap)
                        .padding(.top, Theme.gap)
                    }
                #endif
                tabList(manage: manage, blocked: blocked)
                    .id(currentProfile)
                    .transition(
                        still
                            ? .identity
                            : .asymmetric(
                                insertion: .offset(x: Theme.margin), removal: .identity)
                    )
                    .animation(still ? nil : .smooth(duration: Theme.slide), value: currentProfile)
            }
            if !isPrivate, tabs.archiveFailed {
                Label("Couldn’t archive tabs. They’re still open.", systemImage: "exclamationmark.triangle")
                    .padding(Theme.inset)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
            }
            if !isPrivate, sessions.history?.missedVisit == true {
                Label("Some visits couldn’t be saved to history.", systemImage: "exclamationmark.triangle")
                    .padding(Theme.inset)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                    .padding(Theme.inset)
            }
            #if !PLUME_STORE
                if sessions.updates.ready {
                    UpdateSign(critical: sessions.updates.critical)
                        .buttonStyle(.plain)
                        .padding(Theme.inset)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                        .padding(Theme.inset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            #endif
            if updated {
                Label(
                    "WebKit was updated. Quit and reopen Plume when you’re ready.",
                    systemImage: "arrow.clockwise"
                )
                .padding(Theme.inset)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                .padding(Theme.inset)
            }
        }
        .animation(still ? nil : .smooth(duration: Theme.slide), value: criticalUpdate == nil)
    }

    private func fullSidebar(
        browser: BrowserModel?, back: (() -> Void)?, asking: Bool, covered: Bool, blocked: Bool
    ) -> some View {
        sidebarContent(browser: browser, back: back, covered: covered, blocked: blocked)
            .overlay(alignment: .topLeading) {
                SidebarWindowButtons()
                    .frame(width: Theme.trafficLights, height: Theme.header)
            }
            .overlay(alignment: .topLeading) {
                Button {
                    toggleSidebar()
                } label: {
                    if sidebar.floating, sidebar.fixed {
                        Label("Show Icons Only", systemImage: "sidebar.left")
                    } else if sidebar.floating {
                        Label("Show Sidebar", systemImage: "sidebar.left")
                    } else {
                        Label("Hide Sidebar", systemImage: "sidebar.left")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(asking)
                .help(
                    !sidebar.floating
                        ? Text("Hide Sidebar") : sidebar.fixed ? Text("Show Icons Only") : Text("Show Sidebar")
                )
                .frame(height: Theme.header)
                .padding(.leading, Theme.trafficLights)
            }
    }

    /// Where the visible sidebar ends in the window.
    private var sidebarReach: CGFloat { overhang + sidebar.shown.column(full: sidebarWidth.resting) }

    /// How far a panel over the page covers it.
    private var overhang: CGFloat {
        guard sidebar.floating else { return 0 }
        return sidebarWidth.resting + Theme.inset - sidebar.shown.column(full: sidebarWidth.resting)
    }

    private func sidebarLayer(
        browser: BrowserModel?, back: (() -> Void)?, video: Bool, asking: Bool,
        covered: Bool, blocked: Bool, moving: Bool, presenting: Bool
    ) -> some View {
        let opaque = solid || theme.increased || !active
        // Only a panel over the page has rounded corners and a shadow. The rail is a column like the full sidebar.
        let column = !sidebar.floating
        let shape = RoundedRectangle(cornerRadius: column ? 0 : Theme.indent)
        return ZStack(alignment: .topLeading) {
            if !video, sidebar.floating, sidebar.shown == .rail {
                // The reserved column keeps its glass while the panel stands over it.
                Color.clear
                    .background(opaque ? theme.surface : .clear)
                    .glassEffect(opaque ? .identity : .regular.tint(theme.tint), in: .rect)
                    .frame(width: Theme.rail)
                    .transition(.identity)
            }
            if !video && sidebar.visible {
                ZStack(alignment: .topLeading) {
                    if sidebar.expanded {
                        fullSidebar(
                            browser: browser, back: back, asking: asking, covered: covered,
                            blocked: blocked || moving || presenting
                        )
                        .modifier(SidebarContentWidth(width: sidebarWidth))
                        .transition(SidebarSwap(still: still))
                    } else {
                        sidebarRail(browser: browser, back: back, blocked: blocked || moving || presenting)
                            .overlay(alignment: .top) {
                                SidebarWindowButtons().frame(width: Theme.rail, height: Theme.header)
                            }
                            .disabled(asking || covered)
                            .frame(width: Theme.rail)
                            .transition(SidebarSwap(still: still))
                    }
                }
                .foregroundStyle(theme.ink)
                .modifier(SidebarFrame(expanded: sidebar.expanded, width: sidebarWidth))
                .clipShape(shape)
                .background {
                    if !blocked, !presenting, !moving, tabs.ready, let directory, directory.listings.count > 1 {
                        SidebarSwipe(advance: advanceSpace).accessibilityHidden(true)
                    }
                }
                .background {
                    if !opaque, !asking, !covered, browser?.phase == .ready {
                        SidebarTint(decoration: browser?.navigation.decoration, shape: shape, still: still)
                    }
                }
                .background {
                    if !opaque, let item = listing {
                        shape.fill(item.tint.color.opacity(item.tint == .lagoon ? 0 : (theme.dark ? 0.14 : 0.10)))
                            .animation(still ? nil : .smooth(duration: Theme.slide), value: item.tint)
                    }
                }
                .background(opaque ? theme.surface : .clear, in: shape)
                .glassEffect(opaque ? .identity : .regular.tint(column ? theme.tint : theme.floating), in: shape)
                .overlay { shape.strokeBorder(column ? Color.clear : theme.divider).allowsHitTesting(false) }
                .shadow(color: column ? .clear : theme.shadow, radius: Theme.margin, y: Theme.gap)
                .padding([.leading, .vertical], column ? 0 : Theme.inset)
                .transition(still ? .identity : .move(edge: .leading))
            }
            if !video {
                SidebarEdge(
                    size: sidebar.shown, floating: sidebar.floating, width: sidebarWidth, drag: dragSidebar,
                    finish: finishSidebarDrag, flip: flipSidebar,
                    nudge: { step in changeSidebar { sidebar.nudge(step, width: sidebarWidth) } })
            }
        }
        // Fixed toggles inherit the document’s animation. Only hover needs a separate one.
        .animation(still ? nil : .smooth(duration: Theme.slide), value: sidebar.floating)
    }

    @ViewBuilder private func pageControls(_ browser: BrowserModel, asking: Bool) -> some View {
        if browser.navigation.fingerprintUnavailable, !browser.navigation.showingScripts {
            Label("Fingerprint protection is unavailable on this Mac.", systemImage: "exclamationmark.shield")
                .font(.callout).padding(Theme.inset)
                .background(theme.surface, in: .rect(cornerRadius: Theme.group))
        }
        if !isPrivate {
            SitePanelView(model: sessions.permissions, page: browser.navigation)
            if browser.navigation.showingAlerts, !asking, let site = browser.navigation.secureSite {
                SiteNotificationsView(model: sessions.siteNotifications, page: browser.navigation, site: site)
            }
        }
    }

    private func split(
        _ browser: BrowserModel, peer: BrowserModel?, leading: Bool, prompt: UUID?,
        asking: Bool, covered: Bool, blocked: Bool
    ) -> some View {
        BrowserSplit(
            first: leading ? browser : peer, second: leading ? peer : browser, leading: leading,
            covered: covered, blocked: blocked, prompt: prompt,
            switchSide: {
                if let id = tabs.session.selection, let other = tabs.pair?.other(id) { tabs.select(other) }
            }, separate: tabs.separate, proposedLeft: { tabs.landing?.leading },
            dividerMoved: { tabs.splitDivider = $0 }, retry: tabs.retrySelected, closeTab: tabs.closeSelected,
            play: play
        )
        .overlay(alignment: .topLeading) {
            VStack(spacing: 0) {
                pageControls(browser, asking: asking)
                PagePanel(page: browser.navigation) { tabs.openChild($0, from: browser.navigation) }
            }
            .id(ObjectIdentifier(browser))
            .padding(.leading, overhang)
            .padding(.top, Theme.header)
        }
    }

    var body: some View {
        let covered = sessions.permissions.showingQuitWarning
        let browser = tabs.current as? BrowserModel
        let page = browser?.navigation
        let prompt = isPrivate ? nil : page.flatMap { sessions.permissions.prompt(for: $0) }
        let asking =
            prompt != nil || page?.panels.question != nil || page?.panels.popup != nil || page?.panels.heldApp != nil
        let video = page?.video.presenting == true
        let floating = page?.video.floatingSite
        let size = floating == nil ? Theme.minimum : FloatingVideoModel.size
        let floatAction: (() -> Void)? =
            isPrivate || page?.secureSite == nil
            ? nil
            : {
                if let page { float(page) }
            }
        let source = libraryAccess
        let show: ((LibraryCollection, Bool) -> Void)? = source == nil ? nil : { showLibrary($0, editing: $1) }
        let grid = overview.token != nil
        let interrupted =
            page?.showingAlerts == true || editingSpaces || tabs.editingPin != nil || showingDownloads || library != nil
            || asking || covered
            || video || !active || page?.showingScripts == true
        let peeking = page?.peek != nil
        let cycling = !recent.items.isEmpty
        let blocked = interrupted || grid || peeking || cycling
        let presenting = command && !blocked
        let moving = trip?.flight != nil && !blocked && !still && !presenting
        let canReturn =
            trip.map { route in
                tabs.session.selection == route.pin.id && tabs.selected?.pinned == true
                    && tabs.canReturnToShelf(route.home)
            } ?? false
        let back: (() -> Void)? = canReturn && !blocked && !moving ? { returnToShelf() } : nil
        let emptyTab: (() -> Void)? = tabs.session.tabs.count < 1000 ? { tabs.add() } : nil
        let origin = SidebarOrigin(page?.location ?? .empty)
        // The rail has no room for the host, which a question must never appear without.
        let revealSite = !sidebar.expanded && !video && asking
        let acceptsSplit = tabs.acceptsPage && !blocked && !presenting && !moving && tabs.pair == nil
        let viewport = ZStack {
            if let browser, let id = tabs.session.selection, let left = tabs.leftSide(of: id) {
                split(
                    browser, peer: tabs.companion as? BrowserModel, leading: left, prompt: prompt?.id,
                    asking: asking, covered: covered, blocked: blocked || presenting || moving)
            } else if let browser {
                BrowserView(
                    model: browser, covered: covered, inTransit: moving || presenting || grid || peeking || cycling,
                    retry: tabs.retrySelected,
                    newTab: emptyTab,
                    closeTab: tabs.closeSelected,
                    play: play,
                    openProxySettings: openRouting,
                    openChild: { tabs.openChild($0, from: browser.navigation) },
                    deviceQuestion: prompt?.id, questionInset: overhang
                ) {
                    pageControls(browser, asking: asking)
                }
                .id(ObjectIdentifier(browser))
                #if !PLUME_STORE
                    .onAppear { browser.navigation.openProxySettings = openRouting }
                #endif
                .opacity(moving && !revealingPage ? 0 : 1)
                .disabled(moving)
                .accessibilityHidden(true, isEnabled: moving)
                .allowsHitTesting(!moving)
            }
            if !isPrivate, let file = tabs.localPage {
                HTMLTab(page: file)
                    .id(ObjectIdentifier(file))
                    .disabled(presenting || grid || cycling || covered)
                    .accessibilityHidden(true, isEnabled: presenting || grid || cycling || covered)
            } else if !isPrivate, let addon = tabs.selected?.settings, let options = tabs.settingsPage {
                ExtensionSettingsView(addon: addon, options: options, close: tabs.closeSelected)
                    .id(ObjectIdentifier(options))
                    .disabled(presenting || grid || cycling || covered)
                    .accessibilityHidden(true, isEnabled: presenting || grid || cycling || covered)
            } else if !isPrivate, tabs.addonPage {
                #if !PLUME_STORE
                    if let panel = tabs.extensionPage {
                        ChromeSettingsView(panel: panel, close: tabs.closeSelected)
                            .id(ObjectIdentifier(panel))
                            .disabled(presenting || grid || cycling || covered)
                            .accessibilityHidden(true, isEnabled: presenting || grid || cycling || covered)
                    }
                #endif
            } else if (browser == nil || (moving && !revealingPage)) && tabs.ready && tabs.usesStartPage {
                let pins = shelf
                let prepareFlight = !pins.isEmpty && !still && !moving
                let shelfID = moving ? trip?.home : tabs.session.selection
                StartPageView(
                    name: isPrivate ? String(localized: "Private") : spaceName,
                    privateWindow: isPrivate, pins: pins, focusRequest: searchRequest,
                    tuning: preferences?.shelfTuning ?? .compact,
                    submit: { input in
                        guard let address = SearchProviders.shared.submitted(input) else { return false }
                        return tabs.visitFromStart(address)
                    }, intercept: plays, select: openPin, returning: trip?.home == shelfID ? trip?.pin.id : nil,
                    locate: { rect in
                        if trip?.flight?.to == 0 { trip?.icon = rect }
                    }, actions: shelfActions, exit: shelfExit,
                    openSearch: { frame, draft in
                        guard !blocked, !command else { return }
                        presentCommand()
                        if command { startSearch = (frame, draft) }
                    }, searching: presenting && startSearch != nil
                )
                .id(shelfID)
                .disabled(moving)
                .allowsHitTesting(!moving)
                .accessibilityHidden(true, isEnabled: moving)
                .task(id: prepareFlight) { if prepareFlight { await GenieSheet.prepare() } }
            } else if browser == nil {
                ZStack {
                    Theme.canvas
                    if tabs.ready { Text("Choose a pinned tab or open a new tab.") }
                }
            }
        }
        .modifier(
            ShelfTransition(
                trip: $trip, revealingPage: $revealingPage, captureID: $captureID, tabs: tabs, blocked: blocked,
                still: still, reverseTrip: reverseTrip, beginReturn: beginReturn, focusSearch: focusSearch)
        )
        .modifier(
            ExtensionActivity(
                host: isPrivate ? nil : sessions.space.activityHost(displayingPage: page?.engine == .webKit),
                page: page,
                active: active, ready: tabs.ready && !blocked && !presenting && !moving && browser?.phase == .ready,
                fixed: sidebar.fixed, floating: sidebar.floating)
        )
        #if !PLUME_STORE
            .modifier(ChromeExtensions(page: page, active: active && !isPrivate, proxy: sessions.proxy))
        #endif
        .modifier(
            OverviewPresentation(
                tabs: tabs, overview: overview,
                blocked: interrupted || moving || presenting || peeking || cycling, still: still)
        )
        .modifier(PeekPresentation(tabs: tabs, blocked: interrupted || moving || presenting || grid, still: still))
        .overlay { SplitGuide(model: tabs).allowsHitTesting(false).accessibilityHidden(true) }
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .global)
        } action: { frame in
            splitFrame = frame
            tabs.splitTarget = acceptsSplit ? frame : .null
        }
        .onChange(of: ObjectIdentifier(tabs)) { tabs.splitTarget = acceptsSplit ? splitFrame : .null }
        .onChange(of: acceptsSplit) {
            tabs.splitTarget = acceptsSplit ? splitFrame : .null
        }
        .padding(.top, revealSite ? Theme.header : 0)
        .background(revealSite ? Theme.canvas : .clear)
        .overlay(alignment: .topLeading) {
            if revealSite, let page {
                SiteIdentity(location: page.location)
                    .foregroundStyle(theme.ink)
                    .padding(Theme.space)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.indent))
                    .padding(Theme.gap)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityIdentifier("committedSite")
            }
        }
        .modifier(SidebarColumn(size: video ? .hidden : sidebar.shown, width: sidebarWidth))
        .modifier(
            BrowsingNotice(
                page: page, visible: !blocked && !moving && !presenting && browser?.phase == .ready,
                safeBrowsing: safeBrowsing)
        )
        .overlay(alignment: .topTrailing) {
            let calls = tabs.calls.filter { !$0.hidesCall }
            if !calls.isEmpty, !sidebar.visible || video {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(calls, id: \.searchIdentity) { call in
                        if let site = call.secureSite {
                            HStack(spacing: Theme.gap) {
                                CallDevices(call: call)
                                Text(verbatim: QuestionHeading.wrapped(site)).font(Theme.host)
                                    .accessibilityLabel(Text(verbatim: site))
                                    .accessibilityIdentifier("captureSite")
                                HideCallButton(call: call, site: site)
                                EndCallButton(call: call, site: site)
                            }
                        }
                    }
                }
                .padding(.leading, Theme.inset)
                .padding(.vertical, Theme.compact)
                .foregroundStyle(theme.ink)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.noticeRadius))
                .modifier(HideCallSwipe(calls: calls))
                .padding(Theme.gap)
            } else if let page, let site = page.secureSite, page.showsDeviceAccess, !page.hasCall, !isPrivate, !asking,
                !sidebar.visible || page.scriptSite == nil
            {
                PermissionIndicators(page: page, iconsOnly: true) { sessions.permissions.reset(site) }
                    .font(.callout.weight(.semibold))
                    .fixedSize()
                    .padding(Theme.inset)
                    .glassEffect(.regular.tint(theme.tint), in: .capsule)
                    .padding(Theme.gap)
            }
        }
        .overlay(alignment: .leading) {
            sidebarLayer(
                browser: browser, back: back, video: video, asking: asking, covered: covered,
                blocked: blocked, moving: moving, presenting: presenting
            )
            .disabled(
                page?.showingAlerts == true || grid || peeking || asking || moving
            )
            .environment(\.tabListCovered, presenting || grid || peeking || cycling || tabs.editingPin != nil)
            .accessibilityHidden(true, isEnabled: grid || peeking)
        }
        .overlay {
            if !blocked, !moving, !presenting {
                TabLift(model: tabs).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlayPreferenceValue(DownloadButton.Place.self) { button in
            DownloadArrival(
                model: privateDownloads ?? sessions.downloads, ticket: ticket, button: button,
                isDocked: sidebar.visible && !video, edge: { tabs.sidebarEdge },
                reveal: { withAnimation(still ? nil : .smooth(duration: Theme.slide)) { sidebar.peek() } },
                onOpen: { if sidebar.floating { sidebar.hold($0) } }
            )
            #if DEBUG
                .modifier(
                    FakeDownloadArrival(
                        model: privateDownloads ?? sessions.downloads,
                        cue: tabs.selected.flatMap { tabs.decoration(for: $0.id).title })
                )
            #endif
        }
        .overlayPreferenceValue(TabHover.Target.self) { target in
            if !isPrivate, !blocked, !moving, !presenting, sidebar.visible {
                TabHover(model: tabs, target: target, edge: tabs.sidebarEdge) { open in
                    // Only a panel over the page needs this, so a fixed sidebar never updates the window here.
                    if sidebar.held != (open && sidebar.floating) { sidebar.hold(open) }
                }
            }
        }
        let manage: (() -> Void)? = isPrivate ? nil : { editingSpaces = true }
        let advance: ((Int) -> Void)? = isPrivate ? nil : { direction in advanceSpace(direction) }
        let showOverview: (() -> Void)? =
            cycling || interrupted || peeking || moving || presenting || tabs.overviewTabs.isEmpty || !tabs.ready
            ? nil : { overview.toggle() }
        let canCycle = !interrupted && !grid && !peeking && !moving && !command && tabs.ready
        let presented =
            viewport
            .disabled(cycling)
            .accessibilityHidden(true, isEnabled: cycling)
            .background {
                RecentKeys(tabs: tabs, cycle: recent, enabled: canCycle)
                    .accessibilityHidden(true)
            }
            .overlay {
                if cycling && canCycle {
                    RecentSwitcher(tabs: tabs, cycle: recent).transition(.opacity)
                }
            }
            .animation(still ? nil : .smooth(duration: Theme.questionFade), value: cycling)
            .onChange(of: canCycle) { if !canCycle { recent.cancel() } }
            .onChange(of: ObjectIdentifier(tabs)) { recent.cancel() }
            .focusedSceneValue(
                \.sidebarActions,
                SidebarActions(
                    suspended: page?.showingAlerts == true || cycling || grid || peeking
                        || editingSpaces || tabs.editingPin != nil || showingDownloads || library != nil || asking
                        || covered || video
                        || presenting || moving || !tabs.ready,
                    fixed: sidebar.fixed && !sidebar.floating, tabs: tabs, browser: browser,
                    toggle: toggleSidebar, full: sidebar.shown == .full, flip: flipSidebar,
                    edit: {
                        if tabs.selected?.transient == true { presentCommand(); return }
                        if browser == nil { focusSearch(); return }
                        editAddress()
                    },
                    browse: {
                        browseRequest += 1
                        editingAddress = false
                        sidebar.focus(true)
                    }, returnToShelf: back, newTab: presentCommand, commandPresented: presenting,
                    showStartPage: tabs.canShowStartPage ? { showStartPage() } : nil, library: show,
                    spaces: manage, advanceSpace: advance, showOverview: showOverview, floatVideo: floatAction,
                    privateTransfers: isPrivate ? { showingDownloads = true } : nil)
            )
            .background {
                SidebarTracking(
                    controls: video || covered, reach: sidebarWidth.resting + Theme.inset,
                    edge: { entered in
                        if !sidebar.fixed { sidebar.edge(entered && !grid && active && !asking && !covered && !video) }
                    },
                    panel: { entered in
                        if sidebar.temporary && !asking { sidebar.panel(entered) }
                    },
                    register: { window in
                        directory?.register(window, for: spaceWindow)
                        if active { directory?.rememberSettingsTarget(window: window, tabs: tabs, sessions: sessions) }
                    }
                )
                .accessibilityHidden(true)
            }
            .modifier(
                SpacePresentation(
                    directory: directory, selected: currentProfile,
                    editing: $editingSpaces, choose: { requestedSpace = $0 })
            )
            #if !PLUME_STORE
                .modifier(
                    AssistantConfirmation(
                        root: isPrivate ? nil : original,
                        available: !blocked && !moving && !presenting && tabs.ready, selected: currentProfile,
                        library: source
                    ) { id in
                        guard !isPrivate, tabs.ready, tabs.calls.isEmpty, !asking, !video, !covered, !moving,
                            !presenting, library == nil, !editingSpaces
                        else { return false }
                        if currentProfile != id { await switchSpace(id) }
                        return currentProfile == id
                    }
                )
            #endif
            #if PLUME_STORE
                .modifier(SavedRulesQuestion(routing: sessions.proxy))
            #endif
            .task(id: requestedSpace) {
                guard let id = requestedSpace else { return }
                if !asking, !video, !presenting, !moving, !covered, library == nil { await switchSpace(id) }
                if requestedSpace == id { requestedSpace = nil }
            }
            .task(id: sidebar.waiting) {
                guard sidebar.waiting else { return }
                do { try await Task.sleep(for: SidebarPresentation.dwell) } catch { return }
                if !Task.isCancelled { sidebar.reveal() }
            }
            .onAppear(perform: restoreSidebar)
            .onGeometryChange(for: CGFloat.self) {
                SidebarWidth.limit(in: $0.size.width)
            } action: { limit in
                sidebarWidth.fit(limit)
                withAnimation(still ? nil : .smooth(duration: Theme.slide)) { sidebar.crowd(sidebarWidth.crowded) }
            }
            .onChange(of: sidebarReach, initial: true) { tabs.sidebarEdge = sidebarReach }
            .onChange(of: ObjectIdentifier(tabs)) { tabs.sidebarEdge = sidebarReach }
            #if !PLUME_STORE
                .onChange(of: safeBrowsing && SafeBrowsing.shared.connected && active) {
                    guard active, safeBrowsing, SafeBrowsing.shared.connected, let page, !page.threatChecked,
                        page.threatFailure == .missingKey || page.threatFailure == .pending
                    else { return }
                    page.resumeThreatCheck?()
                }
            #endif
            .onChange(of: active, initial: true) {
                if active { directory?.focused = sessions }
                if !active && !asking && !sidebar.popoverOpen && !sidebar.downloadsOpen { sidebar.reset() }
            }
            .onChange(of: page?.showingScripts == true) { _, showing in
                sidebar.showPopover(showing)
            }
            .onChange(of: grid) { if grid { sidebar.reset() } }
            .onChange(of: video) { if video { sidebar.reset() } }
            .onChange(of: asking) {
                if asking { page?.showingAlerts = false }
                sidebar.edge(false)
                if !asking && sidebar.temporary { sidebar.reset() }
            }
            .onChange(of: origin) {
                if trip?.flight?.to == 1 { trip?.picture = nil }
                captureID = nil
            }
        let decorated = presented.font(Theme.body)
            .background(Theme.canvas.opacity(covered ? 1 : 0))
            .frame(minWidth: size.width, minHeight: size.height)
            .overlay(alignment: .top) {
                if let floating, let page {
                    FloatingVideoView(site: floating, player: page.video)
                        .task {
                            await Task.yield()
                            if !Task.isCancelled { floatingVideo.position(still: still) }
                        }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .containerBackground(.clear, for: .window)
            .modifier(
                CommandPresentation(
                    command: $command, startSearch: startSearch,
                    source: WindowCommands(
                        tabs: tabs, library: source?.store, space: source?.space, proxy: sessions.proxy),
                    blocked: blocked, covered: covered, performCommand: performCommand, intercept: plays)
            )
            .onChange(of: command) { if !command { startSearch = nil } }
            .opacity(covered ? 0 : 1)
            .overlay {
                if covered {
                    ScriptQuitWarning(
                        cancel: { sessions.permissions.showingQuitWarning = false }, quit: sessions.quitWithoutSaving
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
                }
            }
        return decorated.task { await openWindow() }
            .task(
                id: active && tabs.ready && archiveDays > 0 && library == nil && !isPrivate
                    ? ArchiveTrigger(window: ObjectIdentifier(tabs), days: archiveDays) : nil
            ) {
                guard active, tabs.ready, library == nil, archiveDays > 0, let source else { return }
                await source.archive(from: tabs, days: archiveDays)
            }
            .task(id: phase, priority: .utility) {
                guard !isPrivate else { return }
                if phase == .active { sessions.permissions.expireLocations() }
                guard phase == .active, !updated else { return }
                #if DEBUG
                    if CommandLine.arguments.contains("-uitest-webkit-update") {
                        updated = true
                        return
                    }
                #endif
                let changed = await EngineVersion.changed()
                if !Task.isCancelled { updated = changed }
            }
            .accessibilityHidden(true, isEnabled: tabs.editingPin != nil)
            .sheet(item: $tabs.editingPin) { pin in
                PinEditor(model: tabs, pin: pin)
                    .background(PresentationLabel(name: String(localized: "Edit Pin")))
            }
            .sheet(isPresented: $showingDownloads) {
                if let privateDownloads {
                    DownloadsView(model: privateDownloads) { showingDownloads = false }
                        .frame(width: Theme.commandWidth, height: Theme.commandHeight)
                }
            }
            .modifier(
                ExternalLinks(
                    tabs: tabs, blocked: blocked || presenting || moving,
                    rules: original.linkRules, proxyBridge: sessions.space.proxyBridge, join: keepIncoming)
            )
            .modifier(
                HandedLinks(
                    directory: directory, window: spaceWindow, space: currentProfile, isReady: tabs.ready)
            )
            .modifier(
                LibraryPresentation(
                    library: $library, ready: tabs.ready, blocked: asking || covered || video,
                    tabs: tabs, show: show, visit: performCommand)
            )
            .onDisappear(perform: closeWindow)
    }

    private struct ArchiveTrigger: Equatable {
        let window: ObjectIdentifier
        let days: Int
    }

    private func openWindow() async {
        if isPrivate {
            if let privateDownloads { sessions.watch(privateDownloads) }
            await tabs.restore(UUID())
            #if DEBUG
                if CommandLine.arguments.contains("-preview-private-files") { showingDownloads = true }
                if CommandLine.arguments.contains("-preview-overview") {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    overview.toggle()
                }
            #endif
            #if DEBUG
                if CommandLine.arguments.contains("-preview-private-page"),
                    CommandLine.arguments.contains("-uitest-native"),
                    let address = AddressInput.destination("tidewater.example")
                {
                    _ = tabs.visitFromStart(address)
                }
            #endif
            return
        }
        await sessions.finishClosing()
        guard !Task.isCancelled else { return }
        let id = sessions.attach(UUID(uuidString: windowID), tabs: tabs)
        windowID = id.uuidString
        await sessions.restore(tabs, as: id, fresh: tabs.usesStartPage)
        await directory?.load()
        directory?.open(spaceWindow)
        if let space = directory?.spaceAwaitingWindow { await switchSpace(space) }
        #if DEBUG
            if CommandLine.arguments.contains("-preview-floating"), let page = tabs.current?.navigation,
                page.secureSite == "birds.example", let window = NSApplication.shared.keyWindow
            {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard window.isKeyWindow, let content = window.contentView,
                    let browser = tabs.current as? BrowserModel, browser.isPresented(in: content),
                    floatingVideo.enter(window)
                else { return }
                page.video.sample { [floatingVideo, still] in floatingVideo.restore(still: still) }
            }
            if CommandLine.arguments.contains("-preview-alerts-active"), let page = tabs.current?.navigation,
                page.showingAlerts
            {
                await sessions.siteNotifications.allow(page)
            }
            if CommandLine.arguments.contains("-preview-recent") || CommandLine.arguments.contains("-preview-text") {
                do { try await Task.sleep(for: .milliseconds(1250)) } catch { return }
                if CommandLine.arguments.contains("-preview-recent") {
                    recent.step(tabs, backward: false)
                } else {
                    command = true
                }
            }
            if CommandLine.arguments.contains("-preview-peek") || CommandLine.arguments.contains("-preview-mini") {
                do { try await Task.sleep(for: .milliseconds(1300)) } catch { return }
                if let destination = AddressInput.destination("stars.example") {
                    if CommandLine.arguments.contains("-preview-mini") {
                        if original.mini.enqueue(
                            destination, owner: spaceWindow, scripts: sessions.scripts,
                            open: { await keepIncoming($0, space: $1, authorization: nil) })
                        {
                            openScene(id: "mini")
                        }
                    } else {
                        tabs.current?.navigation.peek = PreviewLink(
                            address: destination, point: CGPoint(x: 0.33, y: 0.58))
                    }
                }
            }
            if CommandLine.arguments.contains("-preview-split"), tabs.session.tabs.count >= 8 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                tabs.split(with: tabs.session.tabs[7].id)
                if CommandLine.arguments.contains("-preview-sides") {
                    do { try await Task.sleep(for: .milliseconds(1700)) } catch { return }
                    if let id = tabs.pair?.first { tabs.select(id) }
                    do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                    tabs.separate()
                }
            }
            if CommandLine.arguments.contains("-preview-overview") {
                do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
                overview.toggle()
                if CommandLine.arguments.contains("-preview-overview-motion") {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    overview.choose(nil)
                }
            }
            if CommandLine.arguments.contains("-preview-spaces") {
                if CommandLine.arguments.contains("-preview-switch") {
                    for _ in 0..<3 {
                        do { try await Task.sleep(for: .milliseconds(1700)) } catch { return }
                        advanceSpace(1)
                    }
                } else {
                    editingSpaces = true
                }
            }
            if CommandLine.arguments.contains("-preview-settings") { openSettings() }
        #endif
    }

    private func closeWindow() {
        if let privateDownloads {
            tabs.shutdown()
            sessions.finish(privateDownloads)
            return
        }
        directory?.close(spaceWindow)
        for (registry, cached) in previous.values { registry.detach(cached) }
        previous.removeAll()
        sessions.detach(tabs)
    }
}

#if DEBUG
    #Preview {
        MainWindow(sessions: WindowSessions(), browser: FakePage.preview("Flight feathers"))
    }
#endif
