import SwiftUI

/// Keeps incoming links local to their receiving scene while its registry opens.
struct OrdinaryWindow: View {
    /// Coordinates one profile recovery for every scene.
    let launch: BrowserLaunch
    @State private var links = IncomingLinks()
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
        .onOpenURL { links.receive($0) }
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
