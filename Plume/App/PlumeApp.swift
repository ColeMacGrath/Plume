import SwiftUI

/// The SwiftUI application that opens the browser windows.
///
/// The system restores browser windows using ``MainWindow``. The separate location inspector stays closed at launch.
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
        .commands { SidebarCommands() }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.automatic)
        .defaultSize(width: Theme.window.width, height: Theme.window.height)

        if #available(macOS 27, *) {
            Window("Location Access", id: "location-access") {
                LocationAccess(model: sessions.permissions)
            }
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .windowResizability(.contentSize)
        }
    }
}
