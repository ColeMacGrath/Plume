import SwiftUI

/// All tabs of the space as cards.
struct GridView: View {
    /// The window.
    let stage: Stage
    @State private var position = ScrollPosition()

    var body: some View {
        let space = stage.browser.space, groups = stage.browser.cards
        let geometry = stage.gridGeometry(count: groups.count)
        ScrollView {
            ZStack(alignment: .topLeading) {
                Text(verbatim: space.name)
                    .font(.title.bold())
                    .padding(.leading, geometry.card(0).minX)
                    .padding(.top, geometry.card(0).minY - 46)
                    .accessibilityAddTraits(.isHeader)
                // Only the cards in the window exist, however many tabs there are.
                ForEach(cards(groups, geometry)) { item in
                    let frame = geometry.card(item.index)
                    TabCard(card: item.group, stage: stage, size: frame.size) {
                        CGPoint(x: frame.midX, y: frame.midY - stage.gridScroll)
                    }
                    .frame(width: frame.width, height: frame.height + GridGeometry.labelHeight, alignment: .top)
                    .scaleEffect(stage.place == .held ? 0.94 : 1)
                    .opacity(stage.place == .held ? 0.55 : 1)
                    .offset(x: frame.minX, y: frame.minY)
                    .transition(.scale(0.8).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, minHeight: geometry.height, alignment: .topLeading)
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self, of: \.contentOffset.y) { _, offset in
            guard stage.isPageParked || stage.isGridOpen else { return }
            stage.gridScroll = offset
            let row = geometry.row(at: offset)
            if stage.gridRow != row { stage.gridRow = row }
        }
        .onAppear { position.scrollTo(y: stage.gridScroll) }
        .background {
            SpaceBackdrop(color: space.color)
        }
        .opacity(stage.place == .full && stage.reveal == nil ? 0 : 1)
        .accessibilityAction(.escape) { stage.closeGrid() }
    }

    private struct Card: Identifiable {
        let index: Int
        let group: CardGroup
        var id: UUID { group.id }
    }

    private func cards(_ groups: [CardGroup], _ geometry: GridGeometry) -> [Card] {
        geometry.visible(from: stage.gridRow, count: groups.count).map { Card(index: $0, group: groups[$0]) }
    }
}

#if DEBUG
    #Preview("Two tabs") {
        TouchPreview(prepare: { $0.openGrid() }) { GridView(stage: $0) }
    }
    #Preview("Private") {
        TouchPreview(isPrivate: true, prepare: { $0.openGrid() }) { GridView(stage: $0) }
    }
#endif
