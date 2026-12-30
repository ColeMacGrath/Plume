import SwiftUI

/// The selected item, out of the strip like a keyboard key.
struct StripKey: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme
    /// Keeps the last item, so its words don't vanish while the key goes back in.
    @State private var last = 0

    var body: some View {
        if let strip = stage.strip, let geometry = stage.stripGeometry {
            let index = min(stage.hover ?? last, strip.items.count - 1), isUp = stage.hover != nil
            let first = strip.items[index], further = stage.isFurther ? first.further : nil, item = further ?? first
            let anchor = stage.frame(strip.control).center, slot = geometry.slots[index]
            let foldsIntoMore = stage.card == .more
            let side: CGFloat = foldsIntoMore ? 0 : 16
            let tucked =
                stage.isStripOpen ? DropFrame(slot.x, slot.y, 30, 30) : DropFrame(anchor.x, anchor.y, side, side)
            GlassDrop(
                frame: isUp ? stage.keyFrame(for: index, isFurther: further != nil) ?? tucked : tucked,
                tint: isUp
                    ? strip.glass(of: item)
                    : stage.isStripOpen || foldsIntoMore ? stage.readableTint(scheme) : stage.glassTint(scheme)
            ) {
                VStack(spacing: 3) {
                    StripIcon(item: item, isOnColor: true)
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: geometry.outwardEdge) {
                    if further == nil, first.further != nil { MoreMark(outward: geometry.outward).padding(5) }
                }
                .foregroundStyle(.white)
                .opacity(isUp ? 1 : 0)
                .scaleEffect(isUp ? 1 : 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: stage.hover) { _, hover in
                if let hover { last = hover }
            }
        }
    }
}
