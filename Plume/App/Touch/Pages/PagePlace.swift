import SwiftUI

/// Follows the page from the window to the finger and into its card.
struct PagePlace: ViewModifier {
    /// The window.
    let stage: Stage
    /// The place of the page.
    let pane: CGRect
    /// Whether the bar talks about this tab.
    let isCurrent: Bool

    func body(content: Content) -> some View {
        let isFull = stage.place == .full, rect = isCurrent ? stage.pageRect : pane,
            isHalf = pane.size != stage.pageArea.size
        // A card is filled, whatever the shape of the page.
        let scale = max(rect.width / max(pane.width, 1), rect.height / max(pane.height, 1), 0.01)
        content
            .clipShape(
                PageShape(
                    width: rect.width / scale, height: rect.height / scale,
                    corner: isCurrent && !isFull ? 18 / scale : isHalf && !stage.hidesGap ? 16 : 0)
            )
            .shadow(
                color: .black.opacity(isCurrent && !isFull ? 0.25 : 0), radius: isCurrent && !isFull ? 24 : 0, y: 10
            )
            .scaleEffect(scale, anchor: .topLeading)
            .offset(x: rect.minX, y: rect.minY)
    }
}
