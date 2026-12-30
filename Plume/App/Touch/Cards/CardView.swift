import SwiftUI

/// What is inside the main button once it has grown.
struct CardView: View {
    /// The card.
    let card: StageCard
    /// The window.
    let stage: Stage

    var body: some View {
        Group {
            switch card {
            case .search:
                SearchCard(stage: stage)
                    // Typed words and their results stay in the space they were typed in.
                    .id(stage.browser.space.id)
            case .site: FittedCard(stage: stage) { SiteCard(stage: stage) }
            case .more: FittedCard(stage: stage) { MoreCard(stage: stage) }
            case .question: FittedCard(stage: stage) { AskedQuestion(stage: stage) }
            case .layout: FittedCard(stage: stage) { LayoutCard(stage: stage) }
            case .size: FittedCard(stage: stage) { TextSizeCard(stage: stage) }
            case .pin(let id):
                if let tab = stage.browser.handle(id).record, stage.browser.tabs.canEdit(tab) {
                    FittedCard(stage: stage) { PinCard(pin: tab, stage: stage) }
                } else {
                    // Another window removed the pin while its card was open.
                    Color.clear.onAppear { stage.closeCard() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { stage.closeCard() }
    }
}

#if DEBUG
    #Preview {
        TouchPreview(prepare: { $0.card = .more }) { CardView(card: .more, stage: $0) }
    }
#endif
