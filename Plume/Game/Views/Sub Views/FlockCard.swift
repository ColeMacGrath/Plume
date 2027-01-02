import SwiftUI

/// The card in front of a game that isn't running.
struct FlockCard: View {
    /// The game to start or continue.
    let model: GameModel
    /// Whether this device can't draw the game.
    let hasFailed: Bool
    /// Leaves the game using its window or cover.
    let close: () -> Void

    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        ZStack {
            if hasFailed {
                ContentUnavailableView(
                    "The game can’t start", systemImage: "gamecontroller",
                    description: Text("This device can’t draw it right now."))
            } else if !model.isMoving {
                FlockCardContent(model: model, phase: model.phase, close: close)
                    .transition(OpacityTransition().combined(with: ScaleTransition(isCalm ? 1 : 0.92)))
            }
        }
        .animation(isCalm ? .easeOut(duration: 0.15) : .spring(duration: 0.32, bounce: 0.22), value: model.phase)
    }
}
