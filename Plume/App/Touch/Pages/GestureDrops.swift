import SwiftUI

/// The drops of a pull and of an edge swipe.
struct GestureDrops: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = stage.browser.space.color, isArmed = stage.isPullArmed
        GlassEffectContainer(spacing: Feel.openSpacing) {
            ZStack {
                if stage.isPulling {
                    ForEach(stage.isMac ? [.reload] : PullChoice.allCases, id: \.self) { choice in
                        let isChosen = isArmed && choice == stage.pullChoice, frame = stage.pullFrame(choice)
                        GlassDrop(
                            frame: frame, tint: isChosen ? (choice == .close ? .red : color) : stage.glassTint(scheme)
                        ) {
                            Image(systemName: choice.symbol)
                                .font(.title3.weight(.semibold))
                                .rotationEffect(choice == .reload ? .degrees(stage.pull * 3) : .zero)
                                .foregroundStyle(isChosen ? .white : .primary)
                                .scaleEffect(min(frame.size.width / 42, 1.15))
                        }
                    }
                }
                if let edge = stage.edge {
                    GlassDrop(
                        frame: DropFrame(edge.isForward ? stage.window.size.width + 14 : -14, edge.y, 40, 78),
                        tint: stage.glassTint(scheme)
                    ) { Color.clear }
                    GlassDrop(frame: stage.edgeFrame(edge), tint: edge.isArmed ? color : stage.glassTint(scheme)) {
                        Image(systemName: edge.isForward ? "chevron.forward" : "chevron.backward")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(edge.isArmed ? .white : .primary)
                            .opacity(edge.isPossible ? 1 : 0.35)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
