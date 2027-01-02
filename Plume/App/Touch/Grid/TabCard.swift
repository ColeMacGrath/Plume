import SwiftUI

/// One tab, or two that share the window.
///
/// Tap a tab to open it or swipe to close it. Hold a single tab and carry it onto another to see both.
struct TabCard: View {
    /// The tab, or both halves of a split.
    let card: CardGroup
    /// The window.
    let stage: Stage
    /// Its size.
    let size: CGSize
    /// The middle of the card in the window, where a page opens.
    let middle: () -> CGPoint
    @State private var isTarget = false

    var body: some View {
        let browser = stage.browser, space = browser.space, isCurrent = card.contains(browser.tab)
        let panes = stage.cardPanes(size), shape = RoundedRectangle(cornerRadius: 18)
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                ForEach(card.tabs) { tab in
                    let isUsed = tab === browser.tab
                    let rect =
                        !card.isSplit
                        ? CGRect(origin: .zero, size: size) : tab === card.first ? panes.first : panes.second
                    CardHalf(
                        tab: tab, title: stage.cardTitle(tab), space: space, size: rect.size, isCurrent: isUsed,
                        isSplit: card.isSplit
                    ) {
                        stage.show(tab, from: middle())
                    } close: {
                        stage.closeFromGrid(tab)
                    } separate: {
                        stage.separate(card)
                    }
                    .opacity(isUsed && !stage.isPageParked ? 0 : 1)
                    .offset(x: rect.minX, y: rect.minY)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    isCurrent || isTarget ? AnyShapeStyle(space.color) : AnyShapeStyle(.separator),
                    lineWidth: isTarget ? 5 : isCurrent ? 3 : 0.5
                )
                .opacity(isCurrent && !stage.isPageParked && !isTarget ? 0 : 1)
                .allowsHitTesting(false)
            }
            HStack(spacing: 8) {
                ForEach(card.tabs) { tab in
                    HStack(spacing: 6) {
                        if space.isPrivate {
                            Image(systemName: "theatermasks.fill").font(.caption2).muted()
                        } else {
                            TouchIcon(tab: tab, side: 18)
                        }
                        Text(stage.cardTitle(tab)).font(.footnote.weight(tab === browser.tab ? .semibold : .regular))
                            .lineLimit(1)
                        if tab.isPinned, !card.isSplit {
                            Image(systemName: "pin.fill").font(.caption2).muted()
                        }
                    }
                    .contentShape(.rect)
                    .onTapGesture { stage.show(tab, from: middle()) }
                }
            }
            .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .contentShape([.dragPreview, .contextMenuPreview], shape)
        .scaleEffect(isTarget ? 1.05 : 1)
        .animation(Feel.key, value: isTarget)
        .contextMenu {
            if card.isSplit { Button("Leave split view", systemImage: "rectangle") { stage.separate(card) } }
        }
        .modifier(Carried(card: carried, stage: stage))
        .dropDestination(for: CarriedCard.self, isEnabled: !card.isSplit) { items, _ in
            isTarget = false
            if let item = items.first { stage.join(item.id, on: card, from: middle()) }
        }
        .dropConfiguration { _ in DropConfiguration(operation: .move) }
        .onDropSessionUpdated { session in
            switch session.phase {
            case .entering, .active:
                let next = stage.liftedCard.map { stage.canJoin($0, on: card) } == true
                if next != isTarget { isTarget = next; if next { stage.ticks += 1 } }
            default: isTarget = false
            }
        }
    }

    /// A start page and two tabs together stay where they are.
    private var carried: CarriedCard? {
        card.isSplit || !stage.browser.canSplit(card.first) ? nil : CarriedCard(id: card.id)
    }
}

/// Lets a finger lift a card that can stand beside another one.
private struct Carried: ViewModifier {
    let card: CarriedCard?
    let stage: Stage

    func body(content: Content) -> some View {
        if let card {
            content
                .draggable(card)
                .dragConfiguration(DragConfiguration(allowMove: true))
                .onDragSessionUpdated { session in
                    switch session.phase {
                    case .initial, .active: if stage.liftedCard != card.id { stage.liftedCard = card.id }
                    case .ended: stage.liftedCard = nil
                    default: break
                    }
                }
        } else {
            content
        }
    }
}

#if DEBUG
    #Preview {
        TouchPreview { stage in
            TabCard(
                card: CardGroup(tabs: [stage.browser.tab]), stage: stage, size: CGSize(width: 180, height: 260),
                middle: { .zero })
        }
    }
#endif
