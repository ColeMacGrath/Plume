import SwiftUI

/// Loading runs around the edge of the button.
struct LoadingRim: View {
    /// The window.
    let stage: Stage
    /// Whether it makes room for something else.
    let isHidden: Bool

    var body: some View {
        let tab = stage.browser.tab, progress = tab.progress, isLoading = tab.isLoading && !isHidden
        let color = stage.browser.space.color
        Capsule()
            .trim(from: 0, to: isLoading ? max(progress, 0.06) : 1)
            .stroke(color.mix(with: .white, by: 0.15), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .opacity(isLoading ? 1 : 0)
            .animation(.easeOut(duration: 0.3), value: progress)
            .animation(.easeOut(duration: 0.35), value: isLoading)
            .accessibilityHidden(true)
    }
}
