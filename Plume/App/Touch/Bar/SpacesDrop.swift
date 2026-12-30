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
                // Draw the color glyph as one image so animated glass can't leave a mask over it.
                .drawingGroup()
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

#if DEBUG
    #Preview {
        TouchPreview { SpacesDrop(stage: $0) }
    }
#endif
