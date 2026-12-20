import SwiftUI

/// A separate launch path with no ordinary window restoration, URL handlers, sync or profile registry.
struct AssistantApp: App {
    @Environment(\.openWindow) private var openWindow
    @State private var session: BrowserAssistant
    private let proxy: ProxyController
    #if !DEBUG
        @AppStorage(LocalStorage.proxyKey) private var policy: Data?
    #endif

    /// Creates a temporary session governed by the same global proxy policy as private windows.
    init() {
        #if DEBUG
            UITestOptions.applyAppearance()
            let proxy = ProxyController()
        #else
            let proxy = ProxyController(
                store: LocalProxyStore(storage: LocalStorage()), credentials: KeychainProxyCredentials())
        #endif
        self.proxy = proxy
        _session = State(initialValue: BrowserAssistant(proxy: proxy))
    }

    var body: some Scene {
        Window("Plume Assistant", id: "assistant") {
            AssistantWindow(session: session, end: finish)
                #if !DEBUG
                    .onChange(of: policy) { finish() }
                #endif
                .task {
                    await proxy.load()
                    guard !Task.isCancelled else { return }
                    #if DEBUG
                        if CommandLine.arguments.contains("-uitest-assistant") {
                            if let url = URL(string: "https://birds.example/field-notes"), let address = WebAddress(url)
                            {
                                _ = await session.perform(
                                    BrowserAction(tool: .open, detail: url.absoluteString, address: address))
                            }
                            return
                        }
                    #endif
                    do {
                        try await BrowserTool.serve { [session] request in await session.perform(request) }
                        finish()
                    } catch {
                        session.stop()
                    }
                }
                .onDisappear(perform: finish)
        }
        .windowResizability(.contentMinSize)
        // A command-line launch may have no restored scenes and no open-document event.
        .onChange(of: session.stopped, initial: true) {
            if !session.stopped { openWindow(id: "assistant") }
        }
        .restorationBehavior(.disabled)
        .defaultSize(width: Theme.window.width, height: Theme.window.height)
    }

    private func finish() {
        session.stop()
        NSApplication.shared.terminate(nil)
    }
}
