import SwiftUI

/// Hosts the offline design previews in a separate sandbox.
@main
struct LabApp: App {
    @NSApplicationDelegateAdaptor private var delegate: LabDelegate

    @State private var experiment = UserDefaults.standard.string(forKey: "lab-experiment").flatMap(LabExperiment.init)

    var body: some Scene {
        WindowGroup {
            LabView(experiment: $experiment)
        }
        .defaultSize(width: 1320, height: 816)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Preview") { experiment = nil }
                    .keyboardShortcut("[", modifiers: .command)
            }
        }
    }
}

/// Keeps keyboard focus and the sample wallpaper in a single preview window.
final class LabDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
