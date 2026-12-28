import SwiftUI

/// The glass behind the strip and its items.
///
/// Without a strip, the glass waits in the main button, too small to see. Glass that comes or goes makes the pieces
/// beside it flash.
struct StripPanel: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strip = stage.strip, geometry = stage.stripGeometry, isOpen = stage.isStripOpen
        let anchor = stage.frame(strip?.control ?? .main).center
        let closed = DropFrame(anchor.x, anchor.y, 0, 0, corner: 28)
        GlassDrop(
            frame: isOpen ? geometry?.panel ?? closed : closed,
            tint: stage.stripTint(scheme), part: .strip
        ) {
            if let strip, let geometry {
                StripItems(stage: stage, strip: strip, geometry: geometry)
            }
        }
        .allowsHitTesting(isOpen)
        // On the way in, its items lie over the button and would answer in its place.
        .accessibilityHidden(!isOpen)
        .accessibilityAction(.escape) { stage.closeStrip() }
    }
}
