import SwiftUI

/// Plume on iPhone and iPad.
@main struct TouchApp: App {
    @UIApplicationDelegateAdaptor(HomeActionDelegate.self) private var homeActions
    @State private var launch = TouchLaunch()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            TouchWindow(launch: launch)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: launch.sync.changed()
            case .background: launch.save()
            default: break
            }
        }
    }
}
