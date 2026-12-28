import SwiftUI

/// The dark behind an open strip or card.
///
/// It is a view of its own, so it changes only when a strip or card opens or closes. Together with the button on it,
/// the fade was lost now and then, and the page turned bright in one frame.
struct Shade: View {
    /// The window.
    let stage: Stage

    var body: some View {
        Color.black
            .opacity(stage.card != nil ? 0.22 : stage.isStripOpen ? 0.12 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
