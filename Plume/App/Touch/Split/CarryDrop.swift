import SwiftUI

/// The tab under the finger on its way to one half.
struct CarryDrop: View {
    /// The window.
    let stage: Stage

    var body: some View {
        if stage.lifted == nil, let carry = stage.carry, let point = carry.point {
            GlassDrop(frame: stage.carryFrame(point), tint: stage.browser.space.color, part: .carried) {
                VStack(spacing: 5) {
                    TouchIcon(tab: carry.tab, side: 34)
                        .overlay {
                            RoundedRectangle(cornerRadius: 34 * 0.28).strokeBorder(.white.opacity(0.7), lineWidth: 1.5)
                        }
                    Text(verbatim: carry.side.map(stage.name) ?? carry.tab.title).font(.caption.weight(.semibold))
                        .lineLimit(1).contentTransition(.identity)
                        .padding(.horizontal, 6)
                }
                .foregroundStyle(.white)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
