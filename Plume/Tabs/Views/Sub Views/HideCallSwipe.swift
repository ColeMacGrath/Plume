import SwiftUI

/// Lets a sideways drag put the floating controls of a call away, as ``HideCallButton`` does.
///
/// The controls follow the finger or pointer, and come back when it lets go too early. The call itself goes on.
struct HideCallSwipe: ViewModifier {
    /// The calls these controls stand for.
    let calls: [PageNavigation]
    /// How far a drag has to be heading when it ends.
    private static let distance: CGFloat = 90
    /// Where the controls go once they are let go.
    private static let away: CGFloat = 260
    @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.25))) private var drag: CGFloat = 0
    @State private var gone: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(x: drag + gone)
            .opacity(1 - min(1, abs(drag + gone) / Self.away))
            // Wins over the buttons inside once it moves, so a swipe that starts on End call never ends the call.
            .highPriorityGesture(
                DragGesture(minimumDistance: 10)
                    .updating($drag) { value, drag, _ in drag = value.translation.width }
                    .onEnded { value in
                        let heading = value.predictedEndTranslation
                        guard abs(heading.width) > Self.distance, abs(heading.width) > abs(heading.height) else {
                            return
                        }
                        leave(toward: heading.width < 0 ? -1 : 1)
                    }
            )
            #if os(macOS)
                .background { SidebarSwipe { _ in leave(toward: 0) }.accessibilityHidden(true) }
            #endif
    }

    private func leave(toward side: CGFloat) {
        guard !reduceMotion else { return hide() }
        guard side != 0 else { return withAnimation(.smooth(duration: 0.2)) { hide() } }
        withAnimation(.smooth(duration: 0.25)) {
            gone = side * Self.away
        } completion: {
            hide()
            // SwiftUI can hand the same state back when the controls return, so they must not come back out of sight.
            gone = 0
        }
    }

    private func hide() {
        for call in calls { call.hidesCall = true }
    }
}
