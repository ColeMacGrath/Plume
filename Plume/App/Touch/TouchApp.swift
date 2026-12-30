// plume-allow: SwiftUI’s adaptor for the UIKit delegate that receives Home Screen quick actions.
import SwiftUI

/// Plume on iPhone and iPad.
@main struct TouchApp: App {
    @UIApplicationDelegateAdaptor(HomeActionDelegate.self) private var homeActions
    @State private var launch = TouchLaunch()
    @Environment(\.scenePhase) private var phase
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    var body: some Scene {
        WindowGroup {
            TouchWindow(launch: launch)
        }
        .commands {
            if supportsMultipleWindows {
                SidebarCommands(preferences: launch.settings)
                ReadingCommands()
            }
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
