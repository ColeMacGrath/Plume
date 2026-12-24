import SwiftUI

/// A separate launch path with no ordinary window restoration, URL handlers, sync or profile registry.
struct AssistantApp: App {
    @Environment(\.openWindow) private var openWindow
    @State private var session: BrowserAssistant
    @AppStorage(AssistantAccess.key) private var access: String?
    @AppStorage(AssistantProposal.receipt) private var receipt: String?
    @State private var handoff = AssistantHandoff()
    private let generation: UUID?
    private let proxy: ProxyController
    #if !DEBUG
        @AppStorage(LocalStorage.proxyKey) private var policy: Data?
        @AppStorage(LocalStorage.unsavedStopKey) private var stopped: Int?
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
        let generation = AssistantAccess.grant()
        self.generation = generation
        _session = State(
            initialValue: BrowserAssistant(proxy: proxy) {
                #if DEBUG
                    if CommandLine.arguments.contains("-uitest-assistant") { return true }
                #endif
                return generation != nil && AssistantAccess.grant() == generation && !LocalStorage.stoppedElsewhere
            })
    }

    var body: some Scene {
        Window("Plume Assistant", id: "assistant") {
            AssistantWindow(session: session, end: finish)
                #if !DEBUG
                    .onChange(of: policy) { finish() }
                    .onChange(of: stopped) { if LocalStorage.stoppedElsewhere { finish() } }
                #endif
                .onChange(of: receipt) { handoff.finish(receipt) }
                .onChange(of: access) { finish() }
                .task {
                    await proxy.load()
                    guard !Task.isCancelled else { return }
                    #if DEBUG
                        if CommandLine.arguments.contains("-uitest-assistant") {
                            if let url = URL(string: "https://birds.example/field-notes"), let address = WebAddress(url)
                            {
                                _ = await session.perform(
                                    BrowserAction(
                                        tool: .open, detail: url.absoluteString, address: address, client: "Codex"))
                            }
                            return
                        }
                    #endif
                    guard let generation, AssistantAccess.grant() == generation else { finish(); return }
                    session.propose = { [handoff] action in
                        await handoff.request(action, generation: generation)
                    }
                    defer { AssistantAccess.disconnect() }
                    do {
                        let server = AssistantProtocol(
                            connected: { @MainActor [session] family in
                                guard !session.stopped, family != session.client else { return !session.stopped }
                                session.client = family
                                guard !session.stopped else { return false }
                                AssistantAccess.report(family, generation: generation)
                                return true
                            },
                            perform: { [session] request in
                                await session.perform(request)
                            })
                        try await server.serve()
                        finish()
                    } catch {
                        finish()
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
        handoff.finish(nil)
        session.stop()
        AssistantAccess.disconnect()
        NSApplication.shared.terminate(nil)
    }
}
