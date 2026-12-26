import SwiftUI

/// Choosing by touch when the strip stayed open.
struct StripTouch: ViewModifier {
    /// The window.
    let stage: Stage
    /// Whether it is in use.
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .fingerTouch(isEnabled: isActive) { finger in
                guard let strip = stage.strip, let geometry = stage.stripGeometry else { return }
                // Pulled back toward the button, nothing is chosen.
                let isBack = geometry.isPulledBack(
                    finger.location, start: nil, wentOut: true, isBack: stage.hover == nil)
                if isBack { stage.setHover(nil) } else { stage.item(at: finger.location, in: strip, geometry) }
            } up: { _ in
                if let hover = stage.hover { stage.fire(hover, isFurther: stage.isFurther) }
            } lost: {
                stage.setHover(nil)
            }
    }
}
