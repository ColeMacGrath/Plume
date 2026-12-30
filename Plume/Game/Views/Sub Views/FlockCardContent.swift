import SwiftUI

/// The words and buttons for one phase of the game.
struct FlockCardContent: View {
    /// The game to start or continue.
    let model: GameModel
    /// What the card is about.
    ///
    /// It is a value of its own, so a card that fades away keeps its words.
    let phase: GameModel.Phase

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
            // The largest text shrinks only where a short window leaves no room for it.
            Text(message).font(.body).multilineTextAlignment(.center).minimumScaleFactor(0.4)
            VStack(spacing: 10) {
                Button(action: model.toggle) { Text(action).frame(maxWidth: .infinity) }
                    .prominent()
                    .accessibilityIdentifier("playGame")
                if phase == .paused {
                    Button(action: model.start) { Text("Start over").frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                }
            }
            .controlSize(.extraLarge)
            .frame(maxWidth: 220)
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: .rect(cornerRadius: 28))
    }

    private var title: LocalizedStringKey {
        switch phase {
        case .ending, .over: "Out of feathers"
        case .paused, .playing: "Paused"
        case .ready: "Ink is coming"
        }
    }

    private var message: LocalizedStringKey {
        switch phase {
        case .ending, .over:
            model.score >= model.best && model.score > 0 ? "New best: \(model.score)" : "Score: \(model.score)"
        case .paused, .playing: "\(model.feathers) feathers are waiting."
        case .ready: "Stop the ink on the left. On the right, gates grow your flock and letters bring stronger tools."
        }
    }

    private var action: LocalizedStringKey {
        switch phase {
        case .ending, .over: "Try again"
        case .paused, .playing: "Continue"
        case .ready: "Play"
        }
    }
}
