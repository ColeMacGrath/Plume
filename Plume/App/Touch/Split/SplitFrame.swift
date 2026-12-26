import SwiftUI

/// Marks the page of a split that the bar talks about.
///
/// Without a gap the frame would draw the line that a person chose to hide, so it goes once they have seen it.
struct SplitFrame: View {
    /// The window.
    let stage: Stage
    /// Whether the bar talks about this page.
    let isCurrent: Bool
    @State private var isFaded = false

    var body: some View {
        let isShown = isCurrent && stage.browser.pair != nil && stage.place == .full
        RoundedRectangle(cornerRadius: stage.hidesGap ? 0 : 16, style: .continuous)
            .strokeBorder(stage.browser.space.color, lineWidth: 2.5)
            .opacity(isShown && !(isFaded && stage.hidesGap) ? 1 : 0)
            .animation(Feel.calm, value: isCurrent)
            .animation(Feel.calm, value: isFaded)
            .allowsHitTesting(false)
            .task(id: isShown && stage.hidesGap) {
                isFaded = false
                guard isShown, stage.hidesGap else { return }
                try? await Task.sleep(for: Feel.toastTime)
                if !Task.isCancelled { isFaded = true }
            }
    }
}
