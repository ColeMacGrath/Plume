import SwiftUI

/// The handle between two pages.
///
/// Drag it to resize them, or to the edge to close one half. Hold it for its menu.
struct SplitDivider: View {
    /// The window.
    let stage: Stage
    @GestureState private var isDown = false

    var body: some View {
        if let pair = stage.browser.pair {
            let panes = stage.panes(share: pair.share), rect = panes.divider, isClosing = stage.closingPane != nil
            let hides = stage.hidesGap, long: CGFloat = 44
            let isShown = stage.place == .full && stage.slideDirection == 0 && !stage.isGridShown
            ZStack {
                Capsule().fill(.primary.opacity(isDown ? 0.7 : hides ? 0.22 : 0.4))
                    .frame(width: panes.isStacked ? long : 5, height: panes.isStacked ? 5 : long)
                    .opacity(isClosing ? 0 : 1)
                Image(systemName: "xmark").font(.body.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .glassEffect(.regular.tint(.red), in: .circle)
                    .scaleEffect(isClosing ? 1 : 0.3)
                    .opacity(isClosing ? 1 : 0)
            }
            // Wider than it looks, so a finger finds it. Without a gap only its middle counts, and the pages keep the rest.
            .frame(
                width: panes.isStacked ? (hides ? long * 3 : rect.width) : max(rect.width, 32),
                height: panes.isStacked ? max(rect.height, 32) : (hides ? long * 3 : rect.height)
            )
            .contentShape(.rect)
            // The menu opens beside the handle, not at the end of the separator.
            .contentShape(
                .contextMenuPreview,
                Capsule().size(width: panes.isStacked ? long : 5, height: panes.isStacked ? 5 : long, anchor: .center)
            )
            .contextMenu { SplitActions(hasGapChoice: stage.window.fold == nil) { stage.leaveSplit() } }
            .gesture(
                // A finger that holds still for the menu is never quite still.
                DragGesture(minimumDistance: 4, coordinateSpace: .named(StageView.space))
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged { stage.dividerMoved(by: $0.translation) }
                    .onEnded { _ in stage.dividerReleased(cancelled: false) }
            )
            .onChange(of: isDown) { _, isDown in
                if !isDown { stage.dividerReleased(cancelled: true) }
            }
            .position(x: rect.midX, y: rect.midY)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown && stage.card == nil && !stage.isStripOpen)
            .accessibilityElement()
            .accessibilityLabel("Divider")
            .accessibilityValue(Text(Double(pair.share), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.1 : -0.1
                stage.animate(Feel.page) {
                    stage.browser.share = min(max(pair.share + step, PaneGeometry.least), 1 - PaneGeometry.least)
                }
            }
            .accessibilityAction(named: "Leave split view") { stage.leaveSplit() }
            .accessibilityHidden(!isShown || stage.card != nil)
        }
    }
}
