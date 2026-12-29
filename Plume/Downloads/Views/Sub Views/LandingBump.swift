import SwiftUI

/// Squashes a button once for each file that lands in it.
struct LandingBump: ViewModifier {
    /// The number of files that landed.
    let landings: Int
    /// How far it squashes, where one is a small symbol.
    var strength = 1.0
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: still ? 0 : landings) {
            view, size in
            view.scaleEffect(size)
        } keyframes: { _ in
            KeyframeTrack(\.width) {
                CubicKeyframe(1 + 0.35 * strength, duration: Theme.bump * 0.3)
                CubicKeyframe(1 - 0.1 * strength, duration: Theme.bump * 0.35)
                CubicKeyframe(1, duration: Theme.bump * 0.35)
            }
            KeyframeTrack(\.height) {
                CubicKeyframe(1 - 0.2 * strength, duration: Theme.bump * 0.3)
                CubicKeyframe(1 + 0.2 * strength, duration: Theme.bump * 0.35)
                CubicKeyframe(1, duration: Theme.bump * 0.35)
            }
        }
    }
}

#if DEBUG
    #Preview {
        @Previewable @State var landings = 0
        Button {
            landings += 1
        } label: {
            Text(verbatim: "Land")
        }
        .modifier(LandingBump(landings: landings)).padding()
    }
#endif
