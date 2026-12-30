import SwiftUI

/// The invisible area that takes fingers, the pointer and VoiceOver gestures.
struct FlockTouchArea: View {
    /// The game to steer.
    let model: GameModel
    /// The perspective that turns a position into a place on the sheet.
    let field: FlockField
    /// The middle of the lane chosen with VoiceOver.
    ///
    /// The game moves too often to be observed, so its own place would be out of date here.
    @State private var lane: Float = -0.5

    var body: some View {
        Color.clear
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { model.move(to: field.place(at: $0.location.x)) }
            )
            .onContinuousHover { phase in
                if case .active(let location) = phase { model.move(to: field.place(at: location.x)) }
            }
            .accessibilityRepresentation {
                Slider(value: chosen, in: -0.5...0.5, step: 1) { Text("Feather game") }
                    .accessibilityValue("Feathers: \(model.feathers). Score: \(model.score)")
                    .accessibilityHint(
                        "Swipe up for the right lane with gates and letters, or down for the left lane with ink."
                    )
            }
    }

    /// The lane that VoiceOver moves the flock to.
    private var chosen: Binding<Float> {
        Binding {
            lane
        } set: {
            lane = $0
            model.move(to: $0)
        }
    }
}
