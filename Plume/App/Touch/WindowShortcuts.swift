import SwiftUI

/// Gives the active iPad window first refusal of the system Close and Find shortcuts.
///
/// SwiftUI checks the scene before its command groups. The system can otherwise
/// consume Command-W and Command-F before the browser gets either key.
struct WindowShortcuts: View {
    /// The window receiving keyboard input.
    let stage: Stage
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        if supportsMultipleWindows, phase == .active, stage.commandTarget != nil {
            Button {
                stage.closeShortcut(dismissWindow)
            } label: {
                EmptyView()
            }
            .keyboardShortcut("w")
            .accessibilityHidden(true)
            Button {
                if stage.readablePage != nil { stage.browser.tab.document?.find() }
            } label: {
                EmptyView()
            }
            .keyboardShortcut("f")
            .accessibilityHidden(true)
        }
    }
}
