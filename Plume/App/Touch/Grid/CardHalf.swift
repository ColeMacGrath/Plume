import SwiftUI

/// The picture of one tab, alone on its card or as one half of a split.
struct CardHalf: View {
    /// The tab.
    let tab: TouchTab
    /// What the card may say about it.
    let title: String
    /// The space.
    let space: TouchSpace
    /// Its size.
    let size: CGSize
    /// Whether the bar talks about this tab.
    let isCurrent: Bool
    /// Whether another tab stands beside it.
    let isSplit: Bool
    /// Opens it.
    let open: () -> Void
    /// Closes it.
    let close: () -> Void
    /// Leaves the other tab alone.
    let separate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: Feel.key)) private var swipe: CGFloat = 0

    var body: some View {
        CardPicture(tab: tab, space: space)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .contentShape(.rect)
            .onTapGesture(perform: open)
            .offset(x: reduceMotion ? 0 : swipe)
            .opacity(1 - min(abs(swipe) / Feel.cardClose(size.width), 1) * 0.55)
            .clipped()
            // Let the system lift the card on a hold. A lifted card can't close.
            .simultaneousGesture(
                DragGesture(minimumDistance: 14, coordinateSpace: .named(StageView.space))
                    .updating($swipe) { drag, distance, _ in
                        distance = Self.sideways(drag.translation)
                    }
                    .onEnded { drag in
                        if abs(Self.sideways(drag.translation)) >= Feel.cardClose(size.width) { close() }
                    }
            )
            .overlay(alignment: .topTrailing) {
                Button("Close \(title)", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.bold))
                    .frame(width: 30, height: 30)
                    .glassEffect(.regular.tint(space.color.opacity(0.18)).interactive(), in: .circle)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .buttonStyle(.plain)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(isSplit ? Text("Split view") : Text(verbatim: ""))
            .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { open() }
            .accessibilityAction(named: "Close tab") { close() }
            .accessibilityActions {
                if isSplit { Button("Leave split view", action: separate) }
            }
    }

    /// A mostly vertical movement scrolls the grid.
    private static func sideways(_ travel: CGSize) -> CGFloat {
        abs(travel.width) > 2 * abs(travel.height) ? travel.width : 0
    }
}
