import SwiftUI

/// One piece of Liquid Glass at a place on the stage.
struct GlassDrop<Content: View>: View {
    /// Where it is.
    let frame: DropFrame
    /// The color in the glass.
    var tint: Color?
    /// False leaves the place empty, for a button that is out of use.
    var hasGlass = true
    /// What stands on the glass.
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: frame.size.width, height: frame.size.height)
            .glassEffect(
                hasGlass ? .regular.tint(tint) : .identity,
                in: .rect(cornerRadius: min(frame.corner, min(frame.size.width, frame.size.height) / 2))
            )
            .position(frame.center)
    }
}

extension View {
    /// Follows one finger from down to up on a button of the bar.
    ///
    /// It keeps following far outside the button.
    ///
    /// The whole button answers, not only the symbol in its middle.
    func barTouch(_ control: BarControl, stage: Stage) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect(cornerRadius: 26))
            .fingerTouch {
                stage.fingerMoved(control, start: $0.start, to: $0.location, velocity: $0.velocity)
            } up: {
                stage.fingerUp(control, held: $0.held)
            } lost: {
                stage.fingerLost()
            }
    }
}

#if DEBUG
    #Preview {
        GlassDrop(frame: DropFrame(120, 200, 52, 52), tint: .teal) { Image(systemName: "plus") }
    }
#endif
