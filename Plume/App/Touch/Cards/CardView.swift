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
                // Its field has one line beside the keyboard, so it stops growing like the bar.
                SearchCard(stage: stage).dynamicTypeSize(...BarView.largest)
            case .site: FittedCard(stage: stage) { SiteCard(stage: stage) }
            case .more: FittedCard(stage: stage) { MoreCard(stage: stage) }
            case .question: FittedCard(stage: stage) { AskedQuestion(stage: stage) }
            case .layout: FittedCard(stage: stage) { LayoutCard(stage: stage) }
            case .size: FittedCard(stage: stage) { TextSizeCard(stage: stage) }
            case .pin(let id):
                if let tab = stage.browser.handle(id).record {
                    FittedCard(stage: stage) { PinCard(pin: tab, stage: stage) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { stage.closeCard() }
    }
}
