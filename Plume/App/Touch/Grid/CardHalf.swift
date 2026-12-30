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

    var body: some View {
        CardPicture(tab: tab, space: space)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .contentShape(.rect)
            .onTapGesture(perform: open)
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
}
