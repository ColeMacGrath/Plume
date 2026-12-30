import SwiftUI

/// Gives the glass the height of its content.
///
/// Large text or a small window makes the content scroll instead.
struct FittedCard<Content: View>: View {
    /// The window.
    let stage: Stage
    /// What stands inside.
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { height in
                guard abs(stage.cardHeight - height) > 0.5 else { return }
                stage.animate(Feel.drop) { stage.cardHeight = height }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
    }
}

#if DEBUG
    #Preview {
        TouchPreview { FittedCard(stage: $0) { Text(verbatim: "Card").padding() } }
    }
#endif
