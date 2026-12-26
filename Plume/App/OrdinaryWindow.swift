import SwiftUI

/// Keeps incoming links local to their receiving scene while its registry opens.
struct OrdinaryWindow: View {
    /// Coordinates one profile recovery for every scene.
    let launch: BrowserLaunch
    @State private var links = IncomingLinks()
    #if DEBUG
        @State private var exampleFile: URL?
    #endif
    @Environment(\.appearsActive) private var active

    var body: some View {
        Group {
            if let sessions = launch.sessions {
                document(sessions).environment(links)
                    .modifier(SyncNotice(model: launch.sync, isActive: active))
            } else {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .handlesExternalEvents(preferring: active ? ["*"] : [], allowing: ["*"])
        #if DEBUG
            .task {
                guard CommandLine.arguments.contains("-uitest-local-html") else { return }
                let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".html")
                do {
                    try "<!doctype html><h1>Offline</h1><button onclick=\"this.innerText='Ready'\">Run example</button>"
                    .write(to: url, atomically: true, encoding: .utf8)
                    exampleFile = url
                    links.receive(url)
                } catch { links.rejected = true }
            }
            .onDisappear {
                if let exampleFile { try? FileManager.default.removeItem(at: exampleFile) }
            }
        #endif
        .onOpenURL(perform: links.receive)
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb, perform: links.continueBrowsing)
    }

    private func document(_ sessions: WindowSessions) -> some View {
        MainWindow(sessions: sessions)
            #if DEBUG
                .background {
                    if CommandLine.arguments.contains("-uitest-native") {
                        // Keep other windows out of transparent test attachments.
                        LinearGradient(
                            colors: [Theme.shelfTiles[5], Theme.shelfTiles[3], Theme.shelfTiles[4]],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        .overlay {
                            RadialGradient(
                                colors: [Theme.tileInk.opacity(0.55), .clear],
                                center: .bottomLeading, startRadius: 0, endRadius: Theme.column)
                        }
                        .ignoresSafeArea().accessibilityHidden(true)
                    }
                }
            #endif
            #if !PLUME_STORE
                .task(priority: .utility) {
                    do {
                        // Let the first window render before requesting optional WebKit capabilities.
                        try await Task.sleep(for: .seconds(1))
                    } catch {
                        return
                    }
                    _ = await PrivateWebKit.launchProbe.capabilities()
                }
            #endif
    }
}
