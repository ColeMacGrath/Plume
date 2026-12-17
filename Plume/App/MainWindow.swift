import SwiftUI

extension BrowserModel: TabContent {}

/// Connects the tab list to the selected page in one window.
struct MainWindow: View {
    private let sessions: WindowSessions
    @SceneStorage("tabWindow") private var windowID = ""
    @State private var tabs: TabsModel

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
            initialValue: TabsModel(store: sessions.store, delay: delay) { [space = sessions.space] restoration in
                #if DEBUG
                    if failOnce {
                        failOnce = false
                        return FakePage.preview(phase: .failed)
                    }
                #endif
                return browser ?? Self.makeBrowser(restoration, in: space)
            })
    }

    private static func makeBrowser(_ restoration: PageRestoration, in space: SpacesModel) -> BrowserModel {
        #if DEBUG
            if CommandLine.arguments.contains("-uitest-permission") { return FakePage.website() }
            if CommandLine.arguments.contains("-uitest-navigation") {
                return FakePage.preview("Offline navigation")
            }
        #endif
        return BrowserModel(engine: space.page(restoring: restoration), restoration: restoration)
    }

    var body: some View {
        VStack(spacing: 0) {
            TabsView(model: tabs)
            if let browser = tabs.current as? BrowserModel {
                BrowserView(model: browser, retry: tabs.retrySelected) {
                    SitePanelView(model: sessions.permissions, page: browser.navigation)
                }
                .id(ObjectIdentifier(browser))
                #if DEBUG
                    .task {
                        guard CommandLine.arguments.contains("-uitest-permission") else { return }
                        let page = browser.navigation
                        let active = CommandLine.arguments.contains("-uitest-reduced-permission")
                        page.camera = active
                        page.canAnswer = { true }
                        page.stopCapture = { [weak page] in
                            page?.camera = false
                            page?.microphone = false
                        }
                        guard
                            let request = DeviceRequest(
                                location: page.location, origin: "birds.example",
                                frame: "calls.example", embedded: true, resource: active ? .microphone : .both)
                        else { return }
                        sessions.permissions.request(request, on: page) { [weak page] allowed in
                            if !active { page?.camera = allowed }
                            page?.microphone = allowed
                        }
                    }
                #endif
            } else {
                Spacer()
                if tabs.ready {
                    Text("Choose a pinned tab or open a new tab.")
                }
                Spacer()
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .task {
            let id = sessions.attach(UUID(uuidString: windowID), tabs: tabs)
            windowID = id.uuidString
            await tabs.restore(id)
        }
        .onDisappear { sessions.detach(tabs) }
    }
}

#if DEBUG
    #Preview {
        MainWindow(sessions: WindowSessions(), browser: FakePage.preview("Flight feathers"))
    }
#endif
