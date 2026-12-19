import SwiftUI

/// Keeps incoming links local to their receiving scene while its registry opens.
struct OrdinaryWindow: View {
    /// Coordinates one profile recovery for every scene.
    let launch: BrowserLaunch
    @State private var links = IncomingLinks()
    @State private var documentFile: LocalHTML?
    #if DEBUG
        @State private var exampleFile: URL?
    #endif
    @Environment(\.appearsActive) private var active

    var body: some View {
        Group {
            if let sessions = launch.sessions {
                document(sessions).environment(links)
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
                    documentFile = LocalHTML(url)
                } catch { links.rejected = true }
            }
        #endif
        .onOpenURL { url in
            if let file = LocalHTML(url), documentFile == nil {
                documentFile = file
            } else {
                links.receive(url)
            }
        }
        .sheet(item: $documentFile) { file in
            HTMLSheet(file: file, open: links.receive)
                #if DEBUG
                    .onDisappear {
                        if file.url == exampleFile {
                            exampleFile = nil
                            try? FileManager.default.removeItem(at: file.url)
                        }
                    }
                #endif
        }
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
            .task(priority: .utility) {
                do {
                    // Let the first window render before requesting optional WebKit capabilities.
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                _ = await PrivateWebKit.launchProbe.capabilities()
            }
    }
}
