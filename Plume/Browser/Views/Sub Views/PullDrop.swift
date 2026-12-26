import SwiftUI

/// The drop that comes out at the top while two fingers pull the page down.
///
/// It fills with color once letting go loads the page again. Reload in the menu and Command-R do the same.
struct PullDrop: View {
    /// The gesture on the page.
    let pull: PagePull
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.plumeTheme) private var theme

    var body: some View {
        let distance = pull.distance, isArmed = pull.isArmed, isPlain = solid || theme.increased
        ZStack {
            if distance > 0 {
                Image(systemName: "arrow.clockwise")
                    .font(.title3.weight(.semibold))
                    .rotationEffect(still ? .zero : .degrees(distance * 270))
                    .foregroundStyle(isArmed ? Theme.tileInk : theme.ink)
                    .frame(width: Theme.tile, height: Theme.tile)
                    .background(isPlain ? (isArmed ? Theme.action : theme.surface) : .clear, in: .circle)
                    .glassEffect(isPlain ? .identity : .regular.tint(isArmed ? Theme.action : theme.tint), in: .circle)
                    .overlay { Circle().strokeBorder(theme.divider, lineWidth: Theme.rule) }
                    .opacity(min(1, distance * 2.5))
                    .offset(y: still ? Theme.outer : min(distance, 1) * (Theme.tile + Theme.outer) - Theme.tile)
                    .transition(
                        OpacityTransition().combined(
                            with: OffsetTransition(CGSize(width: 0, height: still ? 0 : -Theme.tile)))
                    )
            }
        }
        .animation(still ? nil : .snappy, value: distance > 0)
        .animation(still ? nil : .snappy, value: isArmed)
        .onChange(of: isArmed) { if isArmed { AlignmentFeedback.tap() } }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

#if DEBUG
    #Preview {
        let pull = PagePull()
        PullDrop(pull: pull)
            .frame(width: Theme.document, height: Theme.shelfArea, alignment: .top)
            .task {
                pull.reload = {}
                _ = pull.move(by: .zero, phase: .began, at: 0)
                if let question = pull.move(by: CGSize(width: 0, height: 8), phase: .changed, at: 0) {
                    pull.answer(true, to: question)
                }
                _ = pull.move(by: CGSize(width: 0, height: 90), phase: .changed, at: 1)
            }
    }
#endif
