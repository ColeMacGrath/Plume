import SwiftUI

/// The entry point of the app, which opens its windows.
///
/// Every window is the same ``MainWindow``. The system adds the standard menus, and brings windows back where they were.
@main
struct PlumeApp: App {
    @NSApplicationDelegateAdaptor private var sessions: WindowSessions
    #if DEBUG
        /// Creates the app, with what a UI test asks for.
        init() {
            UITestOptions.applyAppearance()
        }
    #endif

    var body: some Scene {
        WindowGroup {
            MainWindow(sessions: sessions)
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
        .defaultSize(width: 1320, height: 816)
    }
}
