import SwiftUI

/// The items on the glass of the strip.
struct StripItems: View {
    /// The window.
    let stage: Stage
    /// The open strip.
    let strip: Stage.Strip
    /// Its places.
    let geometry: StripGeometry

    var body: some View {
        let isOpen = stage.isStripOpen, isFlat = geometry.outward.dy != 0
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
}
