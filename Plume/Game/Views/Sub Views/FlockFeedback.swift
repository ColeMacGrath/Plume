import SwiftUI

/// The taps that a device gives for the moments of a game.
struct FlockFeedback: ViewModifier {
    /// The game to follow.
    let model: GameModel

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(trigger: model.collected, collect)
            .sensoryFeedback(trigger: model.kicks, kick)
            .sensoryFeedback(trigger: model.phase, change)
    }

    // A new game starts again at zero, which isn't worth a tap.
    private func collect(_ old: Int, _ new: Int) -> SensoryFeedback? { new > old ? .increase : nil }

    private func kick(_ old: Int, _ new: Int) -> SensoryFeedback? { new > old ? .impact(weight: .heavy) : nil }

    private func change(_ old: GameModel.Phase, _ new: GameModel.Phase) -> SensoryFeedback? {
        old == .playing && (new == .ending || new == .over) ? .error : nil
    }
}
