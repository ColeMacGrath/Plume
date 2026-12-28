import SwiftUI

/// The glass behind the strip and its items.
struct StripPanel: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let strip = stage.strip, let geometry = stage.stripGeometry {
            let isOpen = stage.isStripOpen, isFlat = geometry.outward.dy != 0
            let anchor = stage.frame(strip.control).center
            GlassDrop(
                frame: isOpen ? geometry.panel : DropFrame(anchor.x, anchor.y, 24, 24, corner: 28),
                tint: isOpen ? stage.readableTint(scheme) : stage.glassTint(scheme)
            ) {
                ZStack {
                    ForEach(Array(strip.items.enumerated()), id: \.element.id) { index, item in
                        StripIcon(item: item)
                            .frame(width: isFlat ? geometry.step : 56, height: isFlat ? 56 : geometry.step)
                            .overlay(alignment: geometry.outwardEdge) {
                                if item.hasFurtherAction { MoreMark(outward: geometry.outward).padding(5) }
                            }
                            .contentShape(.rect)
                            .opacity(stage.hover == index ? 0 : 1)
                            .offset(
                                x: isOpen ? geometry.slots[index].x - geometry.panel.center.x : 0,
                                y: isOpen ? geometry.slots[index].y - geometry.panel.center.y : 0
                            )
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { stage.fire(index) }
                            .accessibilityActions {
                                if let further = item.further {
                                    Button(further.title) { stage.fire(index, isFurther: true) }
                                }
                            }
                    }
                }
                .opacity(isOpen ? 1 : 0)
                .scaleEffect(isOpen ? 1 : 0.4)
                .modifier(StripTouch(stage: stage, isActive: strip.isSticky))
            }
            .allowsHitTesting(isOpen)
            .accessibilityAction(.escape) { stage.closeStrip() }
        }
    }
}
