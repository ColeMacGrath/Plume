import SwiftUI

extension BrowserModel: TabContent {}

/// Connects the tab list to the selected page in one window.
struct MainWindow: View {
    private let sessions: WindowSessions
    @SceneStorage("tabWindow") private var windowID = ""
    @State private var tabs: TabsModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.plumeTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.appearsActive) private var active
    @State private var updated = false

    /// Creates a window with its own browser or a supplied preview.
    ///
    /// - Parameters:
    ///   - sessions: The registry for ordinary windows.
    ///   - browser: An optional page supplied by a preview.
    init(sessions: WindowSessions, browser: BrowserModel? = nil) {
        self.sessions = sessions
        #if DEBUG
            var failOnce = CommandLine.arguments.contains("-uitest-page-failure")
            let delay: Duration = CommandLine.arguments.contains("-uitest-sleep") ? .seconds(1) : .seconds(300)
        #else
            let delay: Duration = .seconds(300)
        #endif
        _tabs = State(
            initialValue: TabsModel(store: sessions.store, delay: delay) {
                [
                    space = sessions.space, downloads = sessions.downloads, scripts = sessions.scripts,
                    history = sessions.history
                ] restoration in
                #if DEBUG
                    if failOnce {
                        failOnce = false
                        let model = FakePage.preview(phase: .failed)
                        model.navigation.failure = PageFailure.allCases.first {
                            CommandLine.arguments.contains("-uitest-" + $0.rawValue)
                        }
                        return model
                    }
                #endif
                let model = browser ?? Self.makeBrowser(restoration, in: space)
                if let history, space.identifier != nil {
                    model.navigation.onVisit = { [weak history, weak space] address, title in
                        guard let space, !space.removing, !space.removed else { return }
                        history?.record(address, title: title)
                    }
                }
                model.navigation.scripts = scripts
                model.navigation.downloads = downloads
                model.navigation.pickFiles = UploadPicker.choose
                return model
            })
    }

    private static func makeBrowser(_ restoration: PageRestoration, in space: SpacesModel) -> BrowserModel {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-sidebar") {
                if restoration.address?.authority == "tidewater.example" {
                    return BrowserModel(engine: WebKitPage(restoration: restoration, simulated: UITestOptions.shore))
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
                let engine = WebKitPage(restoration: PageRestoration(address: address), simulated: html)
                engine.uploadExample = address
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-scripts"),
                let address = AddressInput.destination("birds.example")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <title>Field notebook</title>
                    <style>body{font:18px system-ui;margin:12vh auto;padding:2em;max-width:30em}
                    h1{font:42px Georgia}button{font:inherit;padding:.4em 1em}</style>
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
                return BrowserModel(engine: WebKitPage(restoration: PageRestoration(address: address), simulated: html))
            }
            if CommandLine.arguments.contains("-uitest-video"),
                let encoded = ProcessInfo.processInfo.environment["PLUME_TEST_VIDEO"],
                let clip = Data(base64Encoded: encoded),
                let address = AddressInput.destination("video.example")
            {
                let html = """
                    <!doctype html><html lang="en"><meta name="color-scheme" content="light dark">
                    <video controls muted loop aria-label="Teal" width="640" src="data:video/mp4;base64,\(clip.base64EncodedString())"></video>
                    """
                return BrowserModel(engine: WebKitPage(restoration: PageRestoration(address: address), simulated: html))
            }
            if CommandLine.arguments.contains("-uitest-permission") { return FakePage.website() }
            if CommandLine.arguments.contains("-uitest-panels") {
                let engine = WebKitPage()
                engine.showFormExample = true
                return BrowserModel(engine: engine)
            }
            if CommandLine.arguments.contains("-uitest-navigation") {
                return FakePage.preview("Offline navigation")
            }
        #endif
        return BrowserModel(engine: space.page(restoring: restoration), restoration: restoration)
    }

    var body: some View {
        let covered = sessions.permissions.showingQuitWarning
        let opaque = solid || theme.increased || !active
        let browser = tabs.current as? BrowserModel
        HStack(spacing: 0) {
            if browser?.navigation.video.presenting != true {
                VStack(spacing: 0) {
                    if let browser {
                        AddressBar(model: browser)
                            .disabled(browser.phase != .ready)
                            .id(ObjectIdentifier(browser))
                    } else {
                        Spacer().frame(height: Theme.header)
                    }
                    if covered {
                        Spacer()
                    } else {
                        TabsView(model: tabs) { DownloadsView(model: sessions.downloads) }
                    }
                    if sessions.history?.missedVisit == true {
                        Label("Some visits couldn’t be saved to history.", systemImage: "exclamationmark.triangle")
                            .padding(Theme.inset)
                            .background(theme.surface, in: RoundedRectangle(cornerRadius: Theme.inset))
                            .padding(Theme.inset)
                    }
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
                .foregroundStyle(theme.ink)
                .frame(width: Theme.sidebar)
                .frame(maxHeight: .infinity)
                .background(opaque ? theme.surface : .clear)
                .glassEffect(opaque ? .identity : .regular.tint(theme.tint), in: Rectangle())
            }
            if let browser {
                BrowserView(
                    model: browser, covered: covered, retry: tabs.retrySelected,
                    openChild: { tabs.openChild($0, from: browser.navigation) },
                    deviceQuestion: sessions.permissions.prompt(for: browser.navigation)?.id
                ) {
                    SitePanelView(model: sessions.permissions, page: browser.navigation)
                }
                .id(ObjectIdentifier(browser))
            } else {
                ZStack {
                    Theme.canvas
                    if tabs.ready { Text("Choose a pinned tab or open a new tab.") }
                }
            }
        }
        .font(Theme.body)
        .background(Theme.canvas.opacity(covered ? 1 : 0))
        .frame(minWidth: Theme.minimum.width, minHeight: Theme.minimum.height)
        .ignoresSafeArea(.container, edges: .top)
        .containerBackground(.clear, for: .window)
        .disabled(covered)
        .allowsHitTesting(!covered)
        .accessibilityHidden(true, isEnabled: covered)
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
        .task {
            let id = sessions.attach(UUID(uuidString: windowID), tabs: tabs)
            windowID = id.uuidString
            await tabs.restore(id)
        }
        .task(id: phase, priority: .utility) {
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
        .onDisappear { sessions.detach(tabs) }
    }
}

#if DEBUG
    #Preview {
        MainWindow(sessions: WindowSessions(), browser: FakePage.preview("Flight feathers"))
    }
#endif
