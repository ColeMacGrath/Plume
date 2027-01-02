import SwiftUI

/// The words and buttons for one phase of the game.
struct FlockCardContent: View {
    /// The game to start or continue.
    let model: GameModel
    /// What the card is about.
    ///
    /// It is a value of its own, so a card that fades away keeps its words.
    let phase: GameModel.Phase
    /// Leaves a paused or finished game without starting a new round.
    let close: () -> Void

    var body: some View {
        let words = VStack(spacing: 14) {
            Text(title).font(.title2.bold())
            Text(message).font(.body)
        }
        .multilineTextAlignment(.center)
        let buttons = VStack(spacing: 10) {
            Button(action: model.toggle) { Text(action).frame(maxWidth: .infinity) }
                .prominent()
                .accessibilityIdentifier("playGame")
            if phase == .paused {
                Button(action: model.start) { Text("Start over").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass)
            }
            if phase == .paused || phase == .over {
                Button(role: .close, action: close) { Text("Close game").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass)
            }
        }
        .controlSize(.extraLarge)
        .lineLimit(nil)
        .frame(maxWidth: 220)
        let column = VStack(spacing: 14) {
            words
            buttons
        }
        .padding(24)
        .frame(maxWidth: 340)
        // In a short window put the actions beside the words. The largest text can scroll.
        ViewThatFits(in: .vertical) {
            column
            ViewThatFits {
                HStack(spacing: 16) {
                    words
                    buttons
                }
                .padding(16)
                .frame(minWidth: 440, maxWidth: 520)
                ScrollView { column }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: 340)
            }
        }
        .clipShape(.rect(cornerRadius: 28))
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
