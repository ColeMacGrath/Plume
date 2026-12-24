import SwiftUI

/// Only the geometry of a live question, measured relative to the document.
@Observable final class QuestionPlacement {
    /// Last resting bounds, without the card's external padding.
    var bounds: CGRect?
}

/// The silhouette of a droplet widening from the upper edge of the page.
@Animatable
struct QuestionLens: Shape {
    /// How far the material has opened, from zero to one.
    var progress: CGFloat
    /// Maximum corner radius of the resting card.
    let radius: CGFloat
    /// The gap between the top of the document and the resting surface.
    let margin: CGFloat

    /// Draws a short lip that releases as the body reaches its final width.
    ///
    /// - Parameter rect: Available space including the gap above the card.
    /// - Returns: A single closed path without a second overlapping glass surface.
    nonisolated func path(in rect: CGRect) -> Path {
        let t = min(1, max(0, progress))
        let gap = min(margin, rect.height / 2)
        let initial = min(radius * 2.6, rect.width / 2)
        let x = rect.minX + min(radius, rect.width / 4) * (1 - t)
        let y = rect.minY + gap * t
        let width = initial + (rect.width - initial) * t
        let height = (rect.height - gap) * t + gap * 0.5 * (1 - t)
        let r = min(radius, width / 4, height / 2)
        let end = x + width
        let bottom = y + height
        let neck = max(0, 1 - t / 0.75)
        let center = x + min(initial * 0.5 + gap * t * 2, width * 0.5)
        let spread = min(center - x - r, radius * 1.4) * neck
        let top = y - (y - rect.minY) * min(1, 2 * neck)
        var path = Path()
        path.move(to: CGPoint(x: x + r, y: y))
        if spread > 0 {
            path.addLine(to: CGPoint(x: center - spread, y: y))
            path.addCurve(
                to: CGPoint(x: center - spread / 2, y: top),
                control1: CGPoint(x: center, y: y), control2: CGPoint(x: center - spread / 4, y: top))
            path.addLine(to: CGPoint(x: center + spread / 2, y: top))
            path.addCurve(
                to: CGPoint(x: center + spread, y: y),
                control1: CGPoint(x: center + spread / 4, y: top), control2: CGPoint(x: center, y: y))
        }
        path.addLine(to: CGPoint(x: end - r, y: y))
        path.addQuadCurve(to: CGPoint(x: end, y: y + r), control: CGPoint(x: end, y: y))
        path.addLine(to: CGPoint(x: end, y: bottom - r))
        path.addQuadCurve(to: CGPoint(x: end - r, y: bottom), control: CGPoint(x: end, y: bottom))
        path.addLine(to: CGPoint(x: x + r, y: bottom))
        path.addQuadCurve(to: CGPoint(x: x, y: bottom - r), control: CGPoint(x: x, y: bottom))
        path.addLine(to: CGPoint(x: x, y: y + r))
        path.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x, y: y))
        path.closeSubpath()
        return path
    }
}

/// A decorative layer that never holds the question, its controls or an image of the page.
struct QuestionGlass: View {
    /// Whether to return to the frame after the decision has already ended.
    var closing = false
    /// Keeps an existing question still if the window becomes active again.
    var immediate = false
    /// Reports when the controls may appear or the returning glass can be removed.
    var ready: () -> Void = {}
    @State private var changed = false
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let expanded = immediate || changed != closing
        let lens = QuestionLens(progress: expanded ? 1 : 0, radius: Theme.cardRadius, margin: Theme.outer)
        lens.fill(.clear)
            .glassEffect(.regular.tint(theme.tint), in: lens)
            .overlay {
                lens.stroke(
                    LinearGradient(
                        colors: [
                            theme.accent.opacity(expanded ? 0.24 : 0.7), theme.divider,
                            .white.opacity(expanded ? 0.36 : 0.86),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: Theme.hair
                )
            }
            .shadow(color: expanded ? theme.shadow : .clear, radius: Theme.margin, y: Theme.gap)
            .opacity(closing && changed ? 0 : 1)
            .padding(.top, -Theme.outer)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !immediate, !changed else { return }
                let effect =
                    closing ? Animation.easeIn(duration: Theme.questionClose) : .easeOut(duration: Theme.questionOpen)
                withAnimation(effect, completionCriteria: .removed) {
                    changed = true
                } completion: {
                    ready()
                }
            }
    }
}

#if DEBUG
    #Preview("Glass outline") {
        VStack(alignment: .leading, spacing: Theme.gap) {
            ForEach([CGFloat(0.08), 0.32, 0.62, 1], id: \.self) { step in
                let shape = QuestionLens(progress: step, radius: Theme.cardRadius, margin: Theme.outer)
                Color.clear
                    .frame(width: Theme.question, height: Theme.picker)
                    .glassEffect(.regular, in: shape)
                    .overlay { shape.stroke(.white.opacity(0.5), lineWidth: Theme.hair) }
            }
        }
        .padding(Theme.outer)
        .background(LinearGradient(colors: Theme.shelfTiles, startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    #Preview("Opening") {
        QuestionGlass().frame(width: Theme.question, height: Theme.commandInset).padding(Theme.outer)
    }
    #Preview("Returning") {
        QuestionGlass(closing: true).frame(width: Theme.message, height: Theme.picker).padding(Theme.outer)
    }
#endif
