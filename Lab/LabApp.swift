import SwiftUI

/// A separate app for trying the risky parts before they go into Plume.
///
/// It is never shipped.
///
/// It has the same protections as Plume, its own container, and nothing of Plume's data.
@main
struct LabApp: App {
    @NSApplicationDelegateAdaptor private var delegate: LabDelegate

    var body: some Scene {
        // Not `Window`: macOS 27.3 doesn't open that one when the app starts in the background, so nothing would run.
        WindowGroup {
            LabView()
        }
        .defaultSize(width: 1320, height: 816)
        .windowStyle(.hiddenTitleBar)
        .commands {
            // One window is all Lab has. `LabDelegate` closes the other ways to get a second one.
            CommandGroup(replacing: .newItem) {}
        }
    }
}

/// Keeps Lab to one window.
///
/// Without tabs there is no plus button that opens a second window, and quitting with the window leaves nothing for the Dock icon to reopen.
/// ``ExtensionsExperiment`` also refuses to run twice, in case a window appears some other way.
final class LabDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
