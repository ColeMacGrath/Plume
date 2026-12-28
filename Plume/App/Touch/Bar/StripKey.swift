import SwiftUI

/// The selected item, out of the strip like a keyboard key.
///
/// Once it is let go, the same glass flies into the bar with its picture and shrinks to nothing there. Like the glass of
/// the strip, it never leaves the bar.
struct StripKey: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme
    /// Keeps the last item, so its words don't vanish while the key goes back in.
    @State private var last = 0

    var body: some View {
        let strip = stage.strip, geometry = stage.stripGeometry, isUp = stage.hover != nil
        let index = min(stage.hover ?? last, (strip?.items.count ?? 1) - 1), first = strip?.items[index]
        let further = stage.isFurther ? first?.further : nil, item = further ?? first
        let anchor = stage.frame(strip?.landing ?? strip?.control ?? .main).center
        let slot = stage.isStripOpen ? geometry?.slots[index] : nil
        let tucked = slot.map { DropFrame($0.x, $0.y, 30, 30) } ?? DropFrame(anchor.x, anchor.y, 0, 0)
        // It keeps its own color on the way home and only thins out.
        let color = item.flatMap { strip?.glass(of: $0) } ?? stage.browser.space.color
        GlassDrop(
            frame: isUp ? stage.keyFrame(for: index, isFurther: further != nil) ?? tucked : tucked,
            tint: isUp ? color : stage.isStripOpen ? stage.stripTint(scheme) : color.opacity(0), part: .key
        ) {
            if let item, let geometry {
                VStack(spacing: 3) {
                    StripIcon(item: item, isOnColor: true)
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: geometry.outwardEdge) {
                    if further == nil, first?.further != nil { MoreMark(outward: geometry.outward).padding(5) }
                }
                .foregroundStyle(.white)
                .opacity(isUp ? 1 : 0)
                .scaleEffect(isUp ? 1 : 0.5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: stage.hover) { _, hover in
            if let hover { last = hover }
        }
        .onChange(of: strip == nil) { last = 0 }
    }
}
