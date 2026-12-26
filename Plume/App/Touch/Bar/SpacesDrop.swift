import SwiftUI

/// The button with the mark of the space.
struct SpacesDrop: View {
    /// The window.
    let stage: Stage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isVisible = stage.isVisible(.spaces)
        GlassDrop(frame: stage.frame(.spaces), tint: stage.tint(.spaces, in: scheme)) {
            SpaceMark(space: stage.browser.space)
                .opacity(isVisible ? 1 : 0)
                .barTouch(.spaces, stage: stage)
        }
        .allowsHitTesting(isVisible)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spaces")
        .accessibilityValue(stage.browser.space.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { stage.tap(.spaces) }
        .accessibilityHidden(!isVisible)
    }
}
