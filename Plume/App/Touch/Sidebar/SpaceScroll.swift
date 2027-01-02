import SwiftUI

/// Changes the space with a sideways scroll over the sidebar, on a trackpad or with a finger.
///
/// The content follows a little and springs back, so a person feels that there is more on that side.
struct SpaceScroll<Content: View>: View {
    /// How far the content gives way before the space changes.
    static var reach: CGFloat { 36 }

    /// Whether there is another space to go to.
    let isEnabled: Bool
    /// Runs once for each scroll, with one for the next space or minus one for the previous.
    let advance: (Int) -> Void
    /// What scrolls.
    @ViewBuilder let content: Content
    @State private var isMoving = false
    @State private var isDone = false
    /// The side the content is pulled beyond, with zero before its reach.
    @State private var step = 0

    var body: some View {
        GeometryReader { area in
            ScrollView(.horizontal) {
                content.frame(width: area.size.width, height: area.size.height)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.always, axes: .horizontal)
            .scrollDisabled(!isEnabled)
            .onScrollPhaseChange { _, phase in
                // A quick flick can be over before it gets this far, so its own momentum counts too.
                isMoving = phase == .interacting || phase == .decelerating
                if phase == .idle { isDone = false }
                change()
            }
            .onScrollGeometryChange(for: Int.self) { scroll in
                let pull = scroll.contentOffset.x + scroll.contentInsets.leading
                return pull > Self.reach ? 1 : pull < -Self.reach ? -1 : 0
            } action: { _, step in
                self.step = step
                change()
            }
        }
    }

    /// Goes to the next space once for each scroll, whichever of its two reports comes last.
    private func change() {
        guard step != 0, isMoving, !isDone else { return }
        isDone = true
        advance(step)
    }
}

#if DEBUG
    #Preview {
        SpaceScroll(isEnabled: true, advance: { _ in }) { Text(verbatim: "Tabs") }.frame(width: 264, height: 300)
    }
#endif
