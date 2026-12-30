import SwiftUI

/// The feather game in its own window on the Mac, which also closes with ⌘W.
struct GameWindow: View {
    /// Whether the game and the best score stay on the Mac.
    let mode: GameMode
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GameView(mode: mode) { dismiss() }
            .frame(minWidth: Theme.gameMinimum.width, minHeight: Theme.gameMinimum.height)
            .background {
                // The menu’s ⌘W closes tabs, and this window has none.
                Button {
                    dismiss()
                } label: {
                    EmptyView()
                }
                .keyboardShortcut("w")
                .accessibilityHidden(true)
            }
    }
}

#if DEBUG
    #Preview { GameWindow(mode: .forgotten) }
#endif
