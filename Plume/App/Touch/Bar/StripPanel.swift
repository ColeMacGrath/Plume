import SwiftUI

/// The glass behind the strip and its items.
struct StripPanel: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let strip = stage.strip, let geometry = stage.stripGeometry {
            let isOpen = stage.isStripOpen
            let anchor = stage.frame(strip.control).center
            let foldsIntoMore = stage.card == .more
            let side: CGFloat = foldsIntoMore ? 0 : 24
            GlassDrop(
                frame: isOpen ? geometry.panel : DropFrame(anchor.x, anchor.y, side, side, corner: 28),
                tint: isOpen || foldsIntoMore ? stage.readableTint(scheme) : stage.glassTint(scheme)
            ) {
                StripItems(stage: stage, strip: strip, geometry: geometry)
            }
            .accessibilityHidden(!isOpen)
            .allowsHitTesting(isOpen)
            .accessibilityAction(.escape) { stage.closeStrip() }
        }
    }
}
