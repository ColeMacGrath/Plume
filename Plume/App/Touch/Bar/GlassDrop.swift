import SwiftUI

/// One piece of Liquid Glass at a place on the stage.
struct GlassDrop<Content: View>: View {
    /// Where it is.
    let frame: DropFrame
    /// The color in the glass.
    var tint: Color?
    /// False leaves the place empty, for a button that is out of use.
    var hasGlass = true
    /// Which part of the bar it is, so its color is never exactly the color of another part.
    var part = BarPart.other
    /// What stands on the glass.
    @ViewBuilder var content: Content
    @Environment(\.self) private var environment

    /// Half the height of a button, and more for something larger.
    ///
    /// It doesn't follow the size below that. Glass that starts tiny would grow with square corners. The shape itself
    /// limits what is too round for it.
    private var corner: CGFloat { min(frame.corner, max(min(frame.size.width, frame.size.height) / 2, 28)) }

    var body: some View {
        content
            .frame(width: frame.size.width, height: frame.size.height)
            .transaction {
                // The color settles before the movement does. Each frame of it builds the glass again.
                if $0.animation != nil, !environment.accessibilityReduceMotion { $0.animation = Feel.tint }
            } body: {
                $0.modifier(
                    TintedGlass(
                        tint: (tint ?? .clear).resolve(in: environment), corner: corner, hasGlass: hasGlass,
                        part: part))
            }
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
